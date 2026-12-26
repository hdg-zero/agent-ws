#!/usr/bin/python3 -I
"""Rétablit les droits du groupe partagé sur le dossier de projets, en un seul parcours.

Règles appliquées :
- dossiers : 2770, plus une ACL par défaut rwx pour le groupe ;
- fichiers : le groupe reçoit exactement les droits du propriétaire. Un document ne devient donc pas
  exécutable, et un fichier en lecture seule (objets Git) le reste ;
- les propriétaires sont conservés, sauf pour la racine, qui appartient à root ;
- les liens symboliques ne sont jamais suivis.

Le script tourne en root dans une arborescence que l'agent peut modifier à tout moment. Chaque
élément est donc ouvert une fois avec O_NOFOLLOW, puis traité par son descripteur : le remplacer
par un lien pendant le parcours ne redirige pas la modification.
"""

import argparse
import errno
import functools
import grp
import os
import stat
import struct
import sys

ACCESS = "system.posix_acl_access"
DEFAULT = "system.posix_acl_default"
USER_OBJ, USER, GROUP_OBJ, GROUP, MASK, OTHER = 0x01, 0x02, 0x04, 0x08, 0x10, 0x20
NO_ID = 0xFFFFFFFF
RWX, EXEC = 7, 1
MAX_REPORTED = 10


def read_acl(path, name):
    """Retourne l'ACL au format du noyau, ou None si elle est absente."""
    try:
        return os.getxattr(path, name)
    except OSError as exc:
        if exc.errno == errno.ENODATA:
            return None
        raise


def decode(raw):
    """Convertit une ACL du noyau en {(type, id): droits}."""
    return {(tag, ident): perm for tag, perm, ident in struct.iter_unpack("<HHI", raw[4:])}


def encode(acl):
    entries = (struct.pack("<HHI", tag, perm, ident) for (tag, ident), perm in sorted(acl.items()))
    return struct.pack("<I", 2) + b"".join(entries)


def with_mask(acl):
    """Recalcule le masque : union des droits des utilisateurs nommés et des groupes."""
    acl[MASK, NO_ID] = 0
    for (tag, _), perm in acl.items():
        if tag in (USER, GROUP_OBJ, GROUP):
            acl[MASK, NO_ID] |= perm
    return acl


# Un projet ne contient que quelques combinaisons de droits : le calcul est mis en cache.
@functools.lru_cache(maxsize=4096)
def expected_access(current, mode, gid, is_dir):
    acl = decode(current) if current else {
        (USER_OBJ, NO_ID): mode >> 6 & RWX,
        (OTHER, NO_ID): mode & RWX,
    }
    if is_dir:
        acl[USER_OBJ, NO_ID] = RWX
        acl[OTHER, NO_ID] = 0
    owner = acl[USER_OBJ, NO_ID]
    if not owner & EXEC:
        # Retire aussi le bit x que les anciennes versions posaient sur tous les fichiers
        for key in acl:
            if key[0] in (USER, GROUP):
                acl[key] &= ~EXEC
    acl[GROUP_OBJ, NO_ID] = owner
    acl[GROUP, gid] = owner
    return encode(with_mask(acl))


@functools.lru_cache(maxsize=4096)
def expected_default(current, gid):
    acl = decode(current) if current else {(OTHER, NO_ID): 0}
    acl[USER_OBJ, NO_ID] = RWX
    acl[GROUP_OBJ, NO_ID] = RWX
    acl[GROUP, gid] = RWX
    return encode(with_mask(acl))


def fix(fd, gid, uid=-1):
    """Corrige l'élément ouvert par fd (O_PATH). Retourne (est un dossier, a été modifié)."""
    info = os.fstat(fd)
    is_dir = stat.S_ISDIR(info.st_mode)
    if not is_dir and not stat.S_ISREG(info.st_mode):
        return False, False
    path = f"/proc/self/fd/{fd}"
    changed = False
    if info.st_gid != gid or uid not in (-1, info.st_uid):
        os.chown(path, uid, gid)
        changed = True

    current = read_acl(path, ACCESS)
    wanted = expected_access(current, info.st_mode, gid, is_dir)
    if current != wanted:
        os.setxattr(path, ACCESS, wanted)
        changed = True

    if is_dir:
        if stat.S_IMODE(os.fstat(fd).st_mode) != 0o2770:
            os.chmod(path, 0o2770)
            changed = True
        current = read_acl(path, DEFAULT)
        wanted = expected_default(current, gid)
        if current != wanted:
            os.setxattr(path, DEFAULT, wanted)
            changed = True
    return is_dir, changed


class Walker:
    def __init__(self, gid):
        self.gid = gid
        self.seen = self.changed = self.failed = 0

    def report(self, path, exc):
        # Un fichier supprimé pendant le parcours n'est pas une erreur
        if isinstance(exc, FileNotFoundError):
            return
        self.failed += 1
        if self.failed <= MAX_REPORTED:
            print(f"Échec : {path!r} : {exc.strerror}", file=sys.stderr)

    def visit(self, name, path, parent=None, uid=-1):
        """Corrige un élément. Pour un dossier, retourne un descripteur lisible, sinon None."""
        try:
            fd = os.open(name, os.O_PATH | os.O_NOFOLLOW | os.O_CLOEXEC, dir_fd=parent)
        except OSError as exc:
            self.report(path, exc)
            return None
        try:
            self.seen += 1
            is_dir, changed = fix(fd, self.gid, uid)
            self.changed += changed
            if is_dir:
                return os.open(".", os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC, dir_fd=fd)
        except OSError as exc:
            self.report(path, exc)
        finally:
            os.close(fd)
        return None

    def run(self, root):
        fd = self.visit(root, root, uid=0)
        if fd is None:
            return
        # Pile explicite : une arborescence très profonde ne dépasse pas la limite de récursion
        stack = [(fd, root, self.names(fd, root))]
        while stack:
            fd, path, names = stack[-1]
            if not names:
                os.close(fd)
                stack.pop()
                continue
            name = names.pop()
            child_path = f"{path}/{name}"
            child = self.visit(name, child_path, parent=fd)
            if child is not None:
                stack.append((child, child_path, self.names(child, child_path)))

    def names(self, fd, path):
        try:
            return os.listdir(fd)
        except OSError as exc:
            self.report(path, exc)
            return []


def main():
    parser = argparse.ArgumentParser(description="Rétablit les droits du groupe partagé.")
    parser.add_argument("directory")
    parser.add_argument("group")
    args = parser.parse_args()
    try:
        gid = grp.getgrnam(args.group).gr_gid
    except KeyError:
        parser.error(f"groupe introuvable : {args.group}")
    root = os.path.realpath(args.directory)
    if not os.path.isdir(root):
        parser.error(f"dossier introuvable : {args.directory}")

    walker = Walker(gid)
    walker.run(root)
    print(f"{walker.seen} éléments vérifiés, {walker.changed} corrigés, {walker.failed} échecs.")
    return 1 if walker.failed else 0


if __name__ == "__main__":
    sys.exit(main())

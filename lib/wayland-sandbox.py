#!/usr/bin/python3 -I
"""Crée un socket Wayland restreint pour l'utilisateur IA.

Le compositeur crée ce socket à notre demande avec le protocole security-context-v1 : il sait alors
que les applications qui s'y connectent sont isolées, et leur retire la capture d'écran, le clavier
et le pointeur virtuels, ou l'accès au presse-papiers en arrière-plan. L'utilisateur IA n'a plus
besoin d'aucun droit sur le socket principal ni sur /run/user/<uid> de l'utilisateur principal.

La commande est lancée par l'utilisateur principal à chaque démarrage d'un lanceur. Si le socket
répond déjà, elle ne fait rien. Sinon, un petit processus reste actif tant que le compositeur
tourne : sa fin referme le socket restreint.

Codes de retour : 0 socket prêt, 1 erreur, 3 protocole absent du compositeur.
"""

import argparse
import array
import contextlib
import fcntl
import os
import socket
import struct
import sys

MANAGER = "wp_security_context_manager_v1"
DISPLAY, REGISTRY = 1, 2
TIMEOUT = 3


def pack_string(text):
    data = text.encode() + b"\0"
    return struct.pack("=I", len(data)) + data + b"\0" * (-len(data) % 4)


class Client:
    """Client Wayland minimal : registre, synchronisation et envoi de requêtes."""

    def __init__(self, path):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM | socket.SOCK_CLOEXEC)
        self.sock.settimeout(TIMEOUT)
        self.sock.connect(path)
        self.buffer = b""
        self.last_id = REGISTRY
        self.globals = {}
        self.request(DISPLAY, 1, struct.pack("=I", REGISTRY))
        self.roundtrip()

    def new_id(self):
        self.last_id += 1
        return self.last_id

    def request(self, obj, opcode, args=b"", fds=()):
        data = struct.pack("=IHH", obj, opcode, 8 + len(args)) + args
        ancillary = [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", fds))] if fds else []
        self.sock.sendmsg([data], ancillary)

    def events(self):
        while True:
            while len(self.buffer) >= 8:
                obj, opcode, size = struct.unpack_from("=IHH", self.buffer)
                if size < 8:
                    raise ConnectionError("message Wayland invalide")
                if len(self.buffer) < size:
                    break
                payload, self.buffer = self.buffer[8:size], self.buffer[size:]
                yield obj, opcode, payload
            data = self.sock.recv(65536)
            if not data:
                raise ConnectionError("connexion fermée par le compositeur")
            self.buffer += data

    def handle(self, obj, opcode, payload):
        if obj == DISPLAY and opcode == 0:
            _, code, size = struct.unpack_from("=III", payload)
            text = payload[12:12 + size - 1].decode(errors="replace")
            raise ConnectionError(f"erreur du compositeur ({code}) : {text}")
        if obj == REGISTRY and opcode == 0:
            name, size = struct.unpack_from("=II", payload)
            self.globals[payload[8:8 + size - 1].decode()] = name

    def roundtrip(self):
        callback = self.new_id()
        self.request(DISPLAY, 0, struct.pack("=I", callback))
        for obj, opcode, payload in self.events():
            self.handle(obj, opcode, payload)
            if obj == callback:
                return

    def wait_until_closed(self):
        self.sock.settimeout(None)
        with contextlib.suppress(OSError):
            for event in self.events():
                self.handle(*event)


def is_ready(path):
    """Vrai si le socket répond et si le compositeur le considère bien comme restreint."""
    try:
        client = Client(path)
    except OSError:
        return False
    client.sock.close()
    # Un client restreint ne voit jamais le gestionnaire lui-même (imbrication interdite)
    return MANAGER not in client.globals


def create(client, target):
    """Demande au compositeur d'écouter sur target. Retourne le descripteur qui le maintient actif."""
    manager, context = client.new_id(), client.new_id()
    client.request(REGISTRY, 0, struct.pack("=I", client.globals[MANAGER])
                   + pack_string(MANAGER) + struct.pack("=II", 1, manager))
    closed_read, closed_write = os.pipe2(os.O_CLOEXEC)
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM | socket.SOCK_CLOEXEC) as listener:
        # Le dossier est en 2750 : le groupe du socket est celui de l'utilisateur IA
        previous = os.umask(0o117)
        try:
            listener.bind(target)
        finally:
            os.umask(previous)
        listener.listen(64)
        client.request(manager, 1, struct.pack("=I", context), (listener.fileno(), closed_read))
        client.request(context, 1, pack_string("io.github.hdg-zero.agent-ws"))
        client.request(context, 2, pack_string("agent-ws"))
        client.request(context, 3, pack_string(str(os.getpid())))
        client.request(context, 4)
        client.request(context, 0)
        client.roundtrip()
    os.close(closed_read)
    return closed_write


def unlink(path):
    with contextlib.suppress(FileNotFoundError):
        os.unlink(path)


def hold(client, target, keep_open):
    """Processus d'arrière-plan : maintient le socket jusqu'à la fin du compositeur."""
    os.setsid()
    os.chdir("/")
    null = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(null, fd)
    with open(f"{target}.pid", "w", encoding="ascii") as file:
        file.write(f"{os.getpid()}\n")
    client.wait_until_closed()
    unlink(target)
    unlink(f"{target}.pid")
    os.close(keep_open)


def ensure(source, target):
    lock = os.open(f"{target}.lock", os.O_CREAT | os.O_RDWR | os.O_CLOEXEC, 0o600)
    fcntl.flock(lock, fcntl.LOCK_EX)
    if is_ready(target):
        return 0
    unlink(target)
    client = Client(source)
    if MANAGER not in client.globals:
        print("Ce compositeur ne propose pas security-context-v1.", file=sys.stderr)
        return 3
    keep_open = create(client, target)
    if not is_ready(target):
        unlink(target)
        print("Le compositeur n'a pas activé le socket restreint.", file=sys.stderr)
        return 1
    if os.fork() == 0:
        try:
            os.close(lock)
            hold(client, target, keep_open)
        finally:
            os._exit(0)
    return 0


def main():
    parser = argparse.ArgumentParser(description="Crée un socket Wayland restreint.")
    parser.add_argument("source", help="socket du compositeur")
    parser.add_argument("target", nargs="?",
                        help="socket restreint à créer ; sans lui, vérifie seulement le compositeur")
    args = parser.parse_args()
    try:
        if args.target is None:
            return 0 if MANAGER in Client(args.source).globals else 3
        return ensure(args.source, args.target)
    except OSError as exc:
        print(f"Socket Wayland restreint impossible : {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

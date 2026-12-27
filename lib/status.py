#!/usr/bin/python3 -I
"""État et diagnostic d'agent-ws, sans droits particuliers.

`status` lit la configuration, /proc et les groupes de contrôle : aucune commande n'est lancée, ce
qui permet à un shell de bureau de l'appeler souvent. `doctor` vérifie l'installation et donne la
commande qui corrige chaque problème.

Codes de retour : 0 tout va bien, 1 problème trouvé par doctor, 2 configuration absente ou illisible.
"""

import argparse
import grp
import json
import os
import pwd
import re
import shutil
import stat
import subprocess
import sys
from pathlib import Path

LIB = Path(__file__).resolve().parent
CONFIG = Path("/etc/agent-ia-env.conf")
CGROUP = Path("/sys/fs/cgroup/user.slice")
LINGER = Path("/var/lib/systemd/linger")
LOCAL_LIB = Path("/usr/local/lib/agent-ws")
PACKAGE_LIB = Path("/usr/lib/agent-ws")
LABELS = {
    "running": "conteneur actif",
    "idle": "conteneur arrêté, session de l'agent ouverte",
    "stopped": "arrêté",
}


def read_config():
    """Valeurs du fichier écrit par setup, au format CLE="valeur"."""
    text = CONFIG.read_text(encoding="utf-8")
    config = dict(re.findall(r'^([A-Z_]+)="([^"]*)"$', text, re.MULTILINE))
    for key in ("MAIN_USER", "AGENT_USER", "SHARED_GROUP", "SHARED_DIR", "BOX_NAME"):
        if not config.get(key):
            raise ValueError(f"{key} manquant dans {CONFIG}")
    return config


def read_text(path):
    try:
        return path.read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def read_number(path):
    """Nombre lu dans un fichier du noyau, None s'il est absent ou sans limite (« max »)."""
    value = read_text(path)
    return int(value) if value.isdigit() else None


def container_is_running(uid, box):
    """Podman garde un processus conmon par conteneur démarré, avec le nom du conteneur."""
    for entry in os.scandir("/proc"):
        if not entry.name.isdigit():
            continue
        try:
            if entry.stat().st_uid != uid:
                continue
            args = Path(entry.path, "cmdline").read_bytes().split(b"\0")
        except OSError:
            continue
        if os.path.basename(args[0]) == b"conmon" and (b"-n", box.encode()) in zip(args, args[1:]):
            return True
    return False


def memory_used(group):
    """Mémoire hors cache de fichiers récupérable, comme l'affichent podman et docker."""
    current = read_number(group / "memory.current")
    if current is None:
        return None
    match = re.search(r"^inactive_file (\d+)$", read_text(group / "memory.stat"), re.MULTILINE)
    return max(0, current - int(match[1])) if match else current


def collect():
    status = {"version": read_text(LIB / "VERSION"), "configured": False, "state": "stopped"}
    try:
        config = read_config()
        uid = pwd.getpwnam(config["AGENT_USER"]).pw_uid
    except (OSError, ValueError, KeyError):
        return status
    group = CGROUP / f"user-{uid}.slice"
    if container_is_running(uid, config["BOX_NAME"]):
        status["state"] = "running"
    elif (group / f"user@{uid}.service").is_dir():
        status["state"] = "idle"
    cpu = re.search(r"^usage_usec (\d+)$", read_text(group / "cpu.stat"), re.MULTILINE)
    status.update({
        "configured": True,
        "agent_user": config["AGENT_USER"],
        "agent_uid": uid,
        "box": config["BOX_NAME"],
        "shared_dir": config["SHARED_DIR"],
        "wayland_mode": config.get("WAYLAND_MODE", "restricted"),
        "memory_bytes": memory_used(group),
        "memory_limit_bytes": read_number(group / "memory.high"),
        "cpu_usec": int(cpu[1]) if cpu else None,
        "tasks": read_number(group / "pids.current"),
    })
    return status


def print_status(status):
    if not status["configured"]:
        print("agent-ws n'est pas configuré. Lance : agent-ws setup")
        return
    print(f"État            : {LABELS[status['state']]}")
    print(f"Conteneur       : {status['box']} (utilisateur {status['agent_user']})")
    print(f"Dossier partagé : {status['shared_dir']}")
    mode = "restreint" if status["wayland_mode"] == "restricted" else "direct, sans filtrage"
    print(f"Affichage       : {mode}")
    if status["memory_bytes"] is not None:
        line = f"{status['memory_bytes'] / 2**30:.1f} Gio"
        if status["memory_limit_bytes"]:
            line += f" sur {status['memory_limit_bytes'] / 2**30:.1f} Gio"
        print(f"Mémoire         : {line}")


class Report:
    """Résultats du diagnostic. fix est la commande qui corrige, ou une explication."""

    def __init__(self):
        self.failed = 0

    def check(self, condition, good, bad, fix):
        if condition:
            print(f"✓ {good}")
        else:
            self.failed += 1
            print(f"✗ {bad}\n    {fix}")

    @staticmethod
    def note(text, detail):
        print(f"! {text}\n    {detail}")


def has_acl(path, user):
    try:
        result = subprocess.run(["getfacl", "-cp", str(path)], capture_output=True, text=True, check=False)
    except OSError:
        return False
    return f"user:{user}:" in result.stdout


def check_accounts(report, config, main, agent):
    group = config["SHARED_GROUP"]
    try:
        info = grp.getgrnam(group)
    except KeyError:
        report.check(False, "", f"le groupe {group} n'existe pas", "agent-ws setup")
        return
    missing = [user.pw_name for user in (main, agent)
               if user.pw_name not in info.gr_mem and user.pw_gid != info.gr_gid]
    report.check(not missing, f"groupe {group} partagé par {main.pw_name} et {agent.pw_name}",
                 f"absent du groupe {group} : {', '.join(missing)}", "agent-ws setup")
    if not missing and info.gr_gid not in (*os.getgroups(), os.getegid()):
        report.note(f"ta session ne connaît pas encore le groupe {group}",
                    "Ferme ta session et reconnecte-toi.")
    for name in ("subuid", "subgid"):
        report.check(re.search(rf"^{re.escape(agent.pw_name)}:", read_text(Path("/etc", name)), re.MULTILINE),
                     f"plage /etc/{name} de {agent.pw_name}",
                     f"aucune plage /etc/{name} pour {agent.pw_name}", "agent-ws setup")
    report.check((LINGER / agent.pw_name).exists(), "session de l'agent ouverte dès le démarrage",
                 "session de l'agent fermée hors connexion", f"sudo loginctl enable-linger {agent.pw_name}")


def check_files(report, config, main):
    home = os.stat(main.pw_dir)
    report.check(not stat.S_IMODE(home.st_mode) & 0o007, f"{main.pw_dir} fermé aux autres comptes",
                 f"{main.pw_dir} est accessible aux autres comptes", f"chmod 700 {main.pw_dir}")
    shared = Path(config["SHARED_DIR"])
    try:
        info = shared.stat()
        good = (stat.S_IMODE(info.st_mode) & 0o2070 == 0o2070
                and info.st_gid == grp.getgrnam(config["SHARED_GROUP"]).gr_gid)
    except (OSError, KeyError):
        good = False
    report.check(good, f"droits de {shared}", f"{shared} est absent ou n'est pas partagé avec le groupe",
                 "agent-ws fix-perms")


def check_installation(report):
    local, package = ((path / "common.sh").exists() for path in (LOCAL_LIB, PACKAGE_LIB))
    report.check(not (local and package), f"agent-ws {read_text(LIB / 'VERSION')} installé une seule fois",
                 "deux installations : /usr/local masque le paquet Arch",
                 "/usr/lib/agent-ws/scripts/setup-agent-ia-env-noninteractive.sh --update")
    missing = [name for name in ("podman", "distrobox", "setfacl", "sudo") if not shutil.which(name)]
    report.check(not missing, "programmes nécessaires présents",
                 f"programmes absents : {', '.join(missing)}", "agent-ws setup")


def check_limits(report, agent):
    drop_in = Path(f"/etc/systemd/system/user-{agent.pw_uid}.slice.d/50-agent-ws.conf")
    report.check(drop_in.exists(), "limites de ressources de l'agent configurées",
                 "aucune limite de ressources pour l'agent", "agent-ws setup --update")


def check_display(report, config, agent):
    display = os.environ.get("WAYLAND_DISPLAY", "")
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    source = runtime / display
    if not display or not source.is_socket():
        report.note("aucune session Wayland ici", "L'affichage n'a pas été vérifié.")
        return
    if config.get("WAYLAND_MODE", "restricted") == "direct":
        report.note("affichage direct : l'agent peut capturer l'écran et simuler le clavier",
                    "agent-ws setup --update --wayland-mode restricted")
        return
    code = subprocess.run([sys.executable, "-I", str(LIB / "wayland-sandbox.py"), str(source)],
                          capture_output=True, check=False).returncode
    report.check(code == 0, "affichage restreint géré par le compositeur",
                 "le compositeur ne propose pas security-context-v1",
                 "Les commandes s'exécutent sans affichage. Voir le mode direct dans la documentation.")
    open_paths = [str(path) for path in (runtime, source) if has_acl(path, agent.pw_name)]
    report.check(not open_paths, "aucun accès de l'agent à ta session",
                 f"l'agent a un droit sur : {', '.join(open_paths)}",
                 f"setfacl -x u:{agent.pw_name} {' '.join(open_paths)}")
    if config.get("WAYLAND_LEGACY_MOUNT"):
        report.note("le conteneur date d'avant la v2 et monte encore le socket principal",
                    "Il fonctionne. Pour retirer le montage, voir le guide de mise à jour.")


def doctor():
    try:
        config = read_config()
        main, agent = (pwd.getpwnam(config[key]) for key in ("MAIN_USER", "AGENT_USER"))
    except FileNotFoundError:
        print(f"✗ {CONFIG} est absent\n    agent-ws setup")
        return 2
    except (OSError, ValueError) as exc:
        print(f"✗ configuration illisible : {exc}\n    agent-ws setup")
        return 2
    except KeyError as exc:
        print(f"✗ compte introuvable : {exc.args[0]}\n    agent-ws setup")
        return 2
    report = Report()
    check_installation(report)
    check_accounts(report, config, main, agent)
    check_files(report, config, main)
    check_limits(report, agent)
    terminal = config.get("PREFERRED_TERMINAL", "")
    if terminal and not shutil.which(terminal):
        report.note(f"le terminal préféré, {terminal}, n'est pas installé",
                    "Le premier terminal trouvé est utilisé. Pour en choisir un : "
                    "agent-ws setup --update --preferred-terminal NOM")
    check_display(report, config, agent)
    print("\nTout est en ordre." if not report.failed else f"\nProblèmes à corriger : {report.failed}")
    return 1 if report.failed else 0


def main():
    parser = argparse.ArgumentParser(prog="agent-ws", description="État et diagnostic d'agent-ws.")
    commands = parser.add_subparsers(dest="command", required=True)
    status = commands.add_parser("status", help="affiche l'état")
    status.add_argument("--json", action="store_true", help="sortie JSON")
    commands.add_parser("doctor", help="vérifie l'installation")
    args = parser.parse_args()
    if args.command == "doctor":
        return doctor()
    result = collect()
    if args.json:
        print(json.dumps(result, ensure_ascii=False))
    else:
        print_status(result)
    return 0 if result["configured"] else 2


if __name__ == "__main__":
    sys.exit(main())

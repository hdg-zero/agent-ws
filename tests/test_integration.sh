#!/usr/bin/env bash
# Commande agent-ws, intégration à l'hôte et paquet Arch : exécution réelle dans un environnement
# isolé (voir lib-isolated.sh).
#
# Usage : tests/test_integration.sh [racine-du-dépôt]
set -Eeuo pipefail

# shellcheck disable=SC1091
source "$(dirname -- "${BASH_SOURCE[0]}")/lib-isolated.sh" "$@"

NONINT="$S/setup-agent-ia-env-noninteractive.sh"
SUDOERS=/etc/sudoers.d/zz-agent-ws
json_is() { python3 -I -c 'import json, sys; sys.exit(str(json.load(open("/tmp/out"))[sys.argv[1]]) != sys.argv[2])' "$1" "$2"; }
# Processus nommé comme celui que Podman garde pour un conteneur démarré
FAKE_CONMON='import os
os.execv("/usr/bin/python3", ["/usr/bin/conmon", "-I", "-c", "import time; time.sleep(60)", "-n", "agent-ia"])'
fake_conmon() {
  # setpriv directement, sans passer par as_bot : $! est ainsi le PID du processus lui-même
  setpriv --reuid="$1" --regid="$1" --init-groups python3 -I -c "$FAKE_CONMON" &
  CONMON=$!
  sleep 0.5
}
says() { grep -qF -- "$1" /tmp/out; }
silent_on() { ! grep -qF -- "$1" /tmp/out; }

echo "=== 1. Avant l'installation ==="
# Copie seule des fichiers : la commande doit répondre sans configuration
"$S/install-files.sh" "" /usr/local
run agent-ws status --json
check "Sans configuration, le code retour est 2" test "$RC" -eq 2
check "L'état JSON reste lisible" json_is configured False
run agent-ws doctor
check "doctor propose l'installation" says "agent-ws setup"
reset_env

echo "=== 2. Intégration à l'hôte ==="
run "$NONINT" --agent-user "$BOT"
SLICE="/etc/systemd/system/user-$(id -u "$BOT").slice.d/50-agent-ws.conf"
check "Installation" test "$RC" -eq 0
check "Dossier du socket créé par systemd-tmpfiles" test "$(stat -c '%U:%G %a' /run/agent-ws)" = "$MAIN:$BOT 2750"
rm -rf /run/agent-ws
systemd-tmpfiles --create agent-ws.conf
check "Il est recréé au démarrage" test -d /run/agent-ws
check "Limites par défaut" grep -qx "MemoryHigh=75%" "$SLICE"
check "Unité systemd valide" bash -c "! systemd-analyze verify 'user-$(id -u "$BOT").slice' 2>&1 | grep -F 50-agent-ws"
check "Pas d'accès sans mot de passe par défaut" test ! -e "$SUDOERS"
check "Entrée de menu installée" test -f /usr/local/share/applications/agent-ws.desktop
run agent-ws setup --update --cpu-weight 20 --memory-high 6G
check "Les limites se règlent" test "$RC" -eq 0
check "Priorité processeur appliquée" grep -qx "CPUWeight=20" "$SLICE"
check "Mémoire appliquée" grep -qx "MemoryHigh=6G" "$SLICE"
run agent-ws setup --update
check "Les réglages sont conservés" grep -qx "MemoryHigh=6G" "$SLICE"
run agent-ws setup --update --memory-high $'6G\nExecStart=/bin/false'
check "Une limite invalide est refusée" test "$RC" -ne 0
run agent-ws setup --update --cpu-weight 0
check "Une priorité nulle est refusée" test "$RC" -ne 0

echo "=== 3. État et diagnostic ==="
run agent-ws status --json
check "status --json réussit" test "$RC" -eq 0
check "Conteneur arrêté" json_is state stopped
fake_conmon "$BOT"
run agent-ws status --json
check "Conteneur actif" json_is state running
kill "$CONMON"
wait "$CONMON" 2>/dev/null || true
fake_conmon "$MAIN"
run agent-ws status --json
check "Un processus d'un autre compte n'est pas compté" json_is state stopped
kill "$CONMON"
wait "$CONMON" 2>/dev/null || true
run agent-ws status
check "L'état est lisible" says "Conteneur       : agent-ia"
cp /usr/local/sbin/pacman /usr/local/sbin/podman
mkdir -p /var/lib/systemd/linger
touch "/var/lib/systemd/linger/$BOT"
chmod 700 "/home/$MAIN"
run agent-ws doctor
check "doctor ne signale rien sur une installation saine" test "$RC" -eq 0
chmod 755 "/home/$MAIN"
rm "$SLICE"
run agent-ws doctor
check "doctor signale les problèmes par son code retour" test "$RC" -eq 1
check "Le home ouvert est signalé" says "chmod 700 /home/$MAIN"
check "Les limites absentes sont signalées" says "aucune limite de ressources"
chmod 700 "/home/$MAIN"
run agent-ws inconnue
check "Une commande inconnue est refusée" test "$RC" -ne 0

echo "=== 4. Terminal dédié ==="
# Le faux terminal exécute la commande qui suit ses options, comme kitty
# shellcheck disable=SC2016
printf '#!/bin/bash\necho "options $1 $2"\nshift 2\nexec "$@"\n' > /usr/local/bin/kitty
chmod 755 /usr/local/bin/kitty
run agent-ws setup --update --preferred-terminal kitty
run agent-ws terminal id -un
check "La fenêtre porte la classe agent-ws" says "options --class agent-ws"
check "La commande s'exécute sous l'identité de l'agent" grep -qx "$BOT" /tmp/out
run agent-ws terminal bash -c 'exit 7'
check "Le code retour est transmis" test "$RC" -eq 7

echo "=== 5. Accès sans mot de passe facultatif ==="
run agent-ws setup --update --passwordless
check "La règle est installée" test "$(stat -c '%U %a' "$SUDOERS")" = "root 440"
check "Elle est valide" visudo -cq
cp /etc/sudoers /tmp/sudoers.ref
# La configuration habituelle : mot de passe demandé, règles complémentaires lues ensuite
printf 'Defaults secure_path="%s"\nroot ALL=(ALL) ALL\n%s ALL=(ALL) ALL\n@includedir /etc/sudoers.d\n' "$PATH" "$MAIN" > /etc/sudoers
cp /etc/pam.d/sudo /tmp/pam.ref
printf 'auth required pam_deny.so\naccount sufficient pam_permit.so\nsession required pam_permit.so\n' > /etc/pam.d/sudo
run ai id -un
check "Un lanceur fonctionne sans mot de passe ni droits root" grep -qx "$BOT" /tmp/out
run sudo -n true
check "Le compte root demande toujours un mot de passe" test "$RC" -ne 0
cp /tmp/sudoers.ref /etc/sudoers
cp /tmp/pam.ref /etc/pam.d/sudo
run agent-ws setup --update
check "La règle est conservée par une mise à jour" test -e "$SUDOERS"
chmod 750 /etc/sudoers.d
run agent-ws setup
check "La réponse par défaut de l'assistant la conserve" test -e "$SUDOERS"
run agent-ws setup --update --no-passwordless
check "Elle se retire" test ! -e "$SUDOERS"

echo "=== 6. Passage au paquet Arch ==="
"$S/install-files.sh" "" /usr
run agent-ws doctor
check "doctor signale la double installation" says "/usr/local masque le paquet"
run /usr/lib/agent-ws/scripts/setup-agent-ia-env-noninteractive.sh --update
check "La mise à jour depuis le paquet aboutit" test "$RC" -eq 0
check "Les copies de /usr/local sont retirées" bash -c '! ls /usr/local/bin/ai /usr/local/lib/agent-ws /usr/local/share/applications/agent-ws.desktop'
check "La commande vient du paquet" test "$(as_main bash -c 'command -v ai')" = /usr/bin/ai
run ai id -un
check "Les lanceurs du paquet fonctionnent" grep -qx "$BOT" /tmp/out
as_main git init -q /srv/ia-projets/depot
check "Le réglage Git suit le paquet" test "$(as_main git -C /srv/ia-projets/depot config core.sharedRepository)" != ""
run agent-ws setup --launchers-only
check "--launchers-only ne recrée pas de copie" test ! -e /usr/local/bin/ai
run agent-ws doctor
check "doctor ne signale plus la double installation" silent_on "/usr/local masque"

echo "=== 7. Désinstallation ==="
run agent-ws setup --update --passwordless
run agent-ws uninstall --all
check "La désinstallation aboutit" test "$RC" -eq 0
check "Règle sudo, limites et dossier du socket retirés" bash -c "! ls $SUDOERS $SLICE /etc/tmpfiles.d/agent-ws.conf /run/agent-ws"
check "Les fichiers du paquet restent à pacman" test -x /usr/bin/ai

finish

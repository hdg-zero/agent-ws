#!/usr/bin/env bash
# Accès à l'affichage Wayland, avec un compositeur factice, dans un environnement isolé
# (voir lib-isolated.sh).
#
# Usage : tests/test_wayland.sh [racine-du-dépôt]
set -Eeuo pipefail

# shellcheck disable=SC1091
source "$(dirname -- "${BASH_SOURCE[0]}")/lib-isolated.sh" "$@"

NONINT="$S/setup-agent-ia-env-noninteractive.sh"
MAIN_RUNTIME="/run/user/$(id -u "$MAIN")"
RAW="$MAIN_RUNTIME/wayland-1"
install -d -m 700 -o "$MAIN" -g "$MAIN" "$MAIN_RUNTIME"

compositor() {
  if [[ -n "${COMPOSITOR:-}" ]]; then
    kill "$COMPOSITOR"
    wait "$COMPOSITOR" 2>/dev/null || true
    sleep 0.3
  fi
  rm -f "$RAW"
  # setpriv directement, sans passer par as_main : $! est ainsi le PID du compositeur lui-même
  setpriv --reuid="$MAIN" --regid="$MAIN" --init-groups python3 -I /mnt/fake-compositor.py "$RAW" "$@" &
  COMPOSITOR=$!
  while [[ ! -S "$RAW" ]]; do sleep 0.05; done
}
run_gui() { run env XDG_RUNTIME_DIR="$MAIN_RUNTIME" WAYLAND_DISPLAY=wayland-1 "$@"; }
# Interfaces visibles par l'agent sur un socket donné
interfaces() {
  as_bot python3 -I -B - "$1" <<'EOF_PY'
import importlib.util
import sys
spec = importlib.util.spec_from_file_location("sandbox", "/mnt/repo/lib/wayland-sandbox.py")
sandbox = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sandbox)
print("\n".join(sandbox.Client(sys.argv[1]).globals))
EOF_PY
}
agent_sees() { interfaces "$2" | grep -xF "$1"; }
agent_blind() { ! interfaces "$1"; }
no_agent_acl() { [[ "$(getfacl -cp "$1")" != *"user:$BOT:"* ]]; }
link() { echo "/run/user/$(id -u "$BOT")/wayland-agent-ws-$1"; }

run "$NONINT" --agent-user "$BOT" --preferred-terminal faux-terminal
check "Installation sans session graphique" test "$RC" -eq 0
# shellcheck disable=SC2016
printf '#!/bin/bash\necho "terminal $WAYLAND_DISPLAY"\n' > /usr/local/bin/faux-terminal
chmod 755 /usr/local/bin/faux-terminal

echo "=== 1. Mode restreint ==="
compositor
run_gui ai printenv WAYLAND_DISPLAY
check "Le conteneur reçoit un affichage" grep -qx "wayland-agent-ws-box" /tmp/out
check "Le lien vise le socket restreint" test "$(readlink "$(link box)")" = /run/host/run/agent-ws/wayland-1
check "L'agent peut afficher une fenêtre" agent_sees xdg_wm_base "$(link box)"
check "Capture d'écran masquée" bash -c "! grep -q screencopy <<< '$(interfaces "$(link box)")'"
check "Clavier virtuel masqué" bash -c "! grep -q virtual_keyboard <<< '$(interfaces "$(link box)")'"
check "Socket principal inaccessible" agent_blind "$RAW"
check "Aucun droit sur le runtime principal" no_agent_acl "$MAIN_RUNTIME"
PID="$(cat /run/agent-ws/wayland-1.pid)"
run_gui agent-run printenv WAYLAND_DISPLAY
check "agent-run reçoit un affichage" grep -qx "wayland-agent-ws-host" /tmp/out
check "agent-run : même socket restreint" agent_sees xdg_wm_base "$(link host)"
check "Le socket existant est réutilisé" test "$(cat /run/agent-ws/wayland-1.pid)" = "$PID"
run_gui agent-shell
check "agent-shell ouvre le terminal" grep -qx "terminal wayland-agent-ws-host" /tmp/out
check "L'agent ne peut pas remplacer le socket" bash -c "! setpriv --reuid=$BOT --regid=$BOT --init-groups rm -f /run/agent-ws/wayland-1"

run_gui agent-ws doctor
check "doctor confirme l'affichage restreint" grep -qx "✓ affichage restreint géré par le compositeur" /tmp/out
check "doctor confirme l'absence d'accès à la session" grep -qx "✓ aucun accès de l'agent à ta session" /tmp/out
setfacl -m "u:$BOT:x" "$MAIN_RUNTIME"
run_gui agent-ws doctor
check "doctor signale un accès restant" grep -qF "setfacl -x u:$BOT $MAIN_RUNTIME" /tmp/out
setfacl -x "u:$BOT" "$MAIN_RUNTIME"

echo "=== 2. Redémarrage du compositeur ==="
compositor
check "Le processus de maintien s'arrête avec le compositeur" bash -c "! kill -0 $PID"
check "Le socket périmé est retiré" test ! -e /run/agent-ws/wayland-1
run_gui ai true
check "L'affichage est rétabli sans recréer le conteneur" agent_sees xdg_wm_base "$(link box)"
kill -9 "$(cat /run/agent-ws/wayland-1.pid)"
run_gui ai true
check "Un socket orphelin est remplacé" agent_sees xdg_wm_base "$(link box)"

echo "=== 3. Conteneur créé par une version 0.x ==="
setfacl -m "u:$BOT:x" "$MAIN_RUNTIME"
setfacl -m "u:$BOT:rw" "$RAW"
check "Situation de départ : l'agent atteint le socket principal" agent_sees zwlr_screencopy_manager_v1 "$RAW"
sed -i "s|^WAYLAND_LEGACY_MOUNT=.*|WAYLAND_LEGACY_MOUNT=\"$RAW\"|" "$CONF"
# Le conteneur simulé note s'il a pu atteindre l'ancien montage à son démarrage
mv /usr/local/sbin/distrobox /usr/local/sbin/distrobox.ref
cat > /usr/local/sbin/distrobox <<EOF_MOCK
#!/bin/bash
if [[ ! -e /tmp/demarre ]]; then test -e "$RAW" && touch /tmp/demarre; fi
exec /usr/local/sbin/distrobox.ref "\$@"
EOF_MOCK
printf '#!/bin/bash\n[[ -e /tmp/demarre ]] && echo running || echo exited\n' > /usr/local/sbin/podman
chmod 755 /usr/local/sbin/{distrobox,podman}
run_gui ai true
check "Podman atteint l'ancien montage au démarrage" test -e /tmp/demarre
check "Le droit de traverser le runtime principal est retiré ensuite" no_agent_acl "$MAIN_RUNTIME"
rm -f /tmp/demarre
run ai true
check "Même chose sans session graphique" test -e /tmp/demarre
check "Aucun droit restant sans session graphique" no_agent_acl "$MAIN_RUNTIME"
mv /usr/local/sbin/distrobox.ref /usr/local/sbin/distrobox
check "Le socket principal n'est plus utilisable" agent_blind "$RAW"
sed -i 's|^WAYLAND_LEGACY_MOUNT=.*|WAYLAND_LEGACY_MOUNT=""|' "$CONF"

echo "=== 4. Compositeur sans security-context-v1 ==="
compositor --no-security-context
run_gui ai bash -c 'echo "affichage=${WAYLAND_DISPLAY:-aucun}"'
check "La commande s'exécute sans affichage" grep -qx "affichage=aucun" /tmp/out
check "Un avertissement l'explique" grep -q "affichage graphique désactivé" /tmp/out
check "Le socket principal reste inaccessible" agent_blind "$RAW"
run_gui agent-shell
check "agent-shell signale l'absence d'affichage" test "$RC" -ne 0
run_gui agent-ws doctor
check "doctor signale le compositeur" grep -qF "ne propose pas security-context-v1" /tmp/out
run "$NONINT" --launchers-only --wayland-mode direct
run_gui ai printenv WAYLAND_DISPLAY
check "Mode direct : affichage disponible" agent_sees xdg_wm_base "$(link box)"
check "Mode direct : aucun filtrage" agent_sees zwlr_screencopy_manager_v1 "$(link box)"

echo "=== 5. Sans session graphique ==="
run ai bash -c 'echo "affichage=${WAYLAND_DISPLAY:-aucun}"'
check "Une commande s'exécute sans affichage ni avertissement" test "$(cat /tmp/out)" = "affichage=aucun"

echo "=== 6. Désinstallation ==="
run "$NONINT" --launchers-only --wayland-mode restricted
compositor
run_gui ai true
PID="$(cat /run/agent-ws/wayland-1.pid)"
setfacl -m "u:$BOT:x" "$MAIN_RUNTIME"
run_gui "$S/uninstall-agent-ia-env-noninteractive.sh" --all
check "Désinstallation réussie" test "$RC" -eq 0
check "Le processus de maintien est arrêté" bash -c "! kill -0 $PID"
check "Le dossier /run/agent-ws est supprimé" test ! -e /run/agent-ws
check "Les droits sur le runtime principal sont retirés" test "$(getfacl -cp "$MAIN_RUNTIME" | grep -c '^user:[^:]')" -eq 0

kill "$COMPOSITOR"
finish

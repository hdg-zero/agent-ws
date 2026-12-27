# shellcheck shell=bash
# Fonctions communes aux lanceurs. Installé dans /usr/lib/agent-ws par le paquet Arch, ou dans
# /usr/local/lib/agent-ws par le script d'installation.

AGENT_WS_LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
AGENT_WS_CONFIG="/etc/agent-ia-env.conf"
AGENT_WS_RUN="/run/agent-ws"

die() {
  echo "Erreur : $*" >&2
  exit 1
}

print_banner() {
  if [[ -t 2 ]]; then cat "$AGENT_WS_LIB/banner.txt" >&2; fi
}

load_config() {
  [[ -r "$AGENT_WS_CONFIG" ]] || die "configuration introuvable : $AGENT_WS_CONFIG"
  # shellcheck disable=SC1090
  source "$AGENT_WS_CONFIG"
  : "${MAIN_USER:?MAIN_USER manquant dans $AGENT_WS_CONFIG}"
  : "${AGENT_USER:?AGENT_USER manquant dans $AGENT_WS_CONFIG}"
  : "${SHARED_GROUP:?SHARED_GROUP manquant dans $AGENT_WS_CONFIG}"
  : "${SHARED_DIR:?SHARED_DIR manquant dans $AGENT_WS_CONFIG}"
  : "${BOX_NAME:?BOX_NAME manquant dans $AGENT_WS_CONFIG}"
  WAYLAND_MODE="${WAYLAND_MODE:-restricted}"
  AGENT_UID="$(id -u "$AGENT_USER")" || die "utilisateur introuvable : $AGENT_USER"
  AGENT_HOME="$(getent passwd "$AGENT_USER" | cut -d: -f6)"
  AGENT_RUNTIME="/run/user/$AGENT_UID"
}

# Terminal graphique de l'hôte, dans TERM_CMD : celui de la configuration, sinon le premier trouvé.
find_terminal() {
  for TERM_CMD in "${PREFERRED_TERMINAL:-}" foot alacritty kitty gnome-terminal konsole xfce4-terminal; do
    if [[ -n "$TERM_CMD" ]] && command -v "$TERM_CMD" >/dev/null 2>&1; then return 0; fi
  done
  die "aucun terminal graphique compatible (foot, alacritty, kitty, gnome-terminal, konsole, xfce4-terminal)."
}

# Le runtime disparaît après agent-stop : le recréer si nécessaire.
ensure_agent_runtime() {
  local tries
  if [[ -d /run/systemd/system ]]; then
    if [[ -d "$AGENT_RUNTIME" ]] && systemctl is-active --quiet "user@$AGENT_UID.service"; then return 0; fi
    sudo loginctl enable-linger "$AGENT_USER" || true
    sudo systemctl start "user@$AGENT_UID.service" || true
    for (( tries = 0; tries < 30; tries++ )); do
      if [[ -d "$AGENT_RUNTIME" ]]; then return 0; fi
      sleep 0.1
    done
  fi
  if [[ ! -d "$AGENT_RUNTIME" ]]; then
    sudo install -d -m 0700 -o "$AGENT_USER" -g "$AGENT_USER" "$AGENT_RUNTIME"
  fi
}

# Quitter le répertoire courant si l'utilisateur IA ne peut pas y accéder.
leave_private_directory() {
  if ! sudo -u "$AGENT_USER" test -r "$PWD" -a -x "$PWD" 2>/dev/null; then
    cd "$SHARED_DIR" 2>/dev/null || cd /
  fi
}

# Chemin du socket de la session graphique courante, vide s'il n'y en a pas.
current_wayland_socket() {
  local path="${WAYLAND_DISPLAY:-}"
  if [[ -n "$path" && "$path" != /* ]]; then
    path="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$path"
  fi
  if [[ -S "$path" ]]; then printf "%s" "$path"; fi
}

# Un conteneur créé avant la v2 monte le socket principal : Podman doit pouvoir l'atteindre au
# démarrage. Le droit de traverser le runtime principal n'est accordé que pendant ce démarrage,
# car il donnerait aussi accès aux autres sockets ouverts à tous, dont PipeWire (micro et son).
start_legacy_container() {
  local dir state
  if [[ "$WAYLAND_MODE" == direct || -z "${WAYLAND_LEGACY_MOUNT:-}" ]]; then return 0; fi
  dir="$(dirname "$WAYLAND_LEGACY_MOUNT")"
  if [[ ! -d "$dir" ]]; then return 0; fi
  build_agent_env
  state="$(sudo -H -u "$AGENT_USER" env "${AGENT_ENV[@]}" \
    podman container inspect -f "{{.State.Status}}" "$BOX_NAME" 2>/dev/null)" || true
  if [[ "$state" == running ]]; then return 0; fi
  (
    trap 'setfacl -x "u:$AGENT_USER" "$dir" 2>/dev/null || true' EXIT
    setfacl -m "u:$AGENT_USER:x" "$dir"
    sudo -H -u "$AGENT_USER" env "${AGENT_ENV[@]}" distrobox enter --no-workdir "$BOX_NAME" -- true
  )
}

# Donne à l'agent un accès à l'affichage. $1 vaut "box" (conteneur) ou "host".
# Définit AGENT_DISPLAY, vide si aucun affichage n'est disponible.
#   restricted : socket filtré par le compositeur, sans droit sur la session principale
#   direct     : socket principal, sans filtrage, pour les compositeurs sans security-context-v1
prepare_wayland() {
  local where="$1" source target prefix=""
  AGENT_DISPLAY=""
  source="$(current_wayland_socket)"
  if [[ -z "$source" ]]; then return 0; fi

  if [[ "$WAYLAND_MODE" == direct ]]; then
    setfacl -m "u:$AGENT_USER:x" "$(dirname "$source")"
    setfacl -m "u:$AGENT_USER:rw" "$source"
    target="$source"
  else
    # Retire l'accès direct laissé par les versions 0.x
    setfacl -x "u:$AGENT_USER" "$source" "$(dirname "$source")" 2>/dev/null || true
    target="$AGENT_WS_RUN/$(basename "$source")"
    # Créé au démarrage par systemd-tmpfiles, sauf sur une installation qui n'a pas été mise à jour
    if [[ ! -d "$AGENT_WS_RUN" ]]; then
      sudo install -d -m 2750 -o "$MAIN_USER" -g "$AGENT_USER" "$AGENT_WS_RUN"
    fi
    if ! python3 -I "$AGENT_WS_LIB/wayland-sandbox.py" "$source" "$target"; then
      echo "Attention : affichage graphique désactivé. Si ton compositeur ne gère pas security-context-v1, voir le mode direct dans la documentation d'installation." >&2
      return 0
    fi
  fi

  # Un nom relatif dans le runtime de l'agent convient à toutes les applications
  if [[ "$where" == box ]]; then prefix="/run/host"; fi
  AGENT_DISPLAY="wayland-agent-ws-$where"
  sudo -u "$AGENT_USER" ln -sfn "$prefix$target" "$AGENT_RUNTIME/$AGENT_DISPLAY"
}

# Environnement passé aux programmes de l'agent, dans le tableau AGENT_ENV.
build_agent_env() {
  AGENT_ENV=(
    "XDG_RUNTIME_DIR=$AGENT_RUNTIME"
    "DBUS_SESSION_BUS_ADDRESS=unix:path=$AGENT_RUNTIME/bus"
    "HOME=$AGENT_HOME"
    "USER=$AGENT_USER"
    "LOGNAME=$AGENT_USER"
    "SHELL=/bin/bash"
  )
  if [[ -n "${AGENT_DISPLAY:-}" ]]; then
    AGENT_ENV+=(
      "WAYLAND_DISPLAY=$AGENT_DISPLAY"
      "XDG_SESSION_TYPE=wayland"
      "ELECTRON_OZONE_PLATFORM_HINT=wayland"
      "MOZ_ENABLE_WAYLAND=1"
      "GDK_BACKEND=wayland"
      "QT_QPA_PLATFORM=wayland"
      "DISPLAY="
    )
  fi
}

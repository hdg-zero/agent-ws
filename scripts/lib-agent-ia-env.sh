#!/usr/bin/env bash

# Guard contre le double-sourcing
[[ -n "${_LIB_AGENT_IA_ENV_LOADED:-}" ]] && return 0
_LIB_AGENT_IA_ENV_LOADED=1

_AGENT_WS_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# Fichiers annexes installés sur l'hôte, propriété de root
AGENT_WS_LIB_DIR="/usr/local/lib/agent-ws"
# Socket Wayland restreint, voir lib/wayland-sandbox.py
AGENT_WS_RUN_DIR="/run/agent-ws"
AGENT_WS_LAUNCHERS=(agent-ia-enter agent-shell agent-run ai agent-fix-perms agent-stop)

bold() { printf "\033[1m%s\033[0m\n" "$*" >&2; }
info() { printf "\n[INFO] %s\n" "$*" >&2; }
warn() { printf "\n[ATTENTION] %s\n" "$*" >&2; }
err() { printf "\n[ERREUR] %s\n" "$*" >&2; }

print_agent_ws_banner() { cat "$_AGENT_WS_ROOT/lib/banner.txt" >&2; }

command_exists() { command -v "$1" >/dev/null 2>&1; }

# Crée un fichier temporaire dans $_AGENT_IA_WORK_DIR si disponible, sinon dans /tmp.
_make_temp() {
  if [[ -n "${_AGENT_IA_WORK_DIR:-}" ]]; then
    mktemp "${_AGENT_IA_WORK_DIR}/tmp.XXXXXX"
  else
    mktemp
  fi
}

# Valide qu'un identifiant (nom d'utilisateur, groupe, etc.) ne contient que des caractères sûrs.
validate_identifier() {
  local label="$1" value="$2"
  if [[ ! "$value" =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]]; then
    err "$label invalide : '$value'. Utilise uniquement lettres, chiffres, tirets et underscores."
    exit 1
  fi
}

# Valide qu'un chemin est absolu, ne contient pas de traversée (..) et utilise des caractères sûrs.
validate_path() {
  local label="$1" value="$2"
  if [[ ! "$value" =~ ^/[a-zA-Z0-9/_.-]+$ || "$value" =~ \.\. ]]; then
    err "$label invalide : '$value'. Le chemin doit être absolu, ne pas contenir de '..' et n'utiliser que des caractères sûrs."
    exit 1
  fi
}

# Valide une référence d'image OCI. Elle est écrite dans un fichier lu ensuite par les lanceurs.
validate_image() {
  if [[ ! "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9./:@_-]*$ ]]; then
    err "Image OCI invalide : '$1'."
    exit 1
  fi
}

validate_wayland_mode() {
  if [[ "$1" != restricted && "$1" != direct ]]; then
    err "Mode Wayland invalide : '$1'. Valeurs possibles : restricted, direct."
    exit 1
  fi
}

validate_setup_values() {
  validate_identifier "Nom de l'utilisateur principal" "$MAIN_USER"
  validate_identifier "Nom d'utilisateur IA" "$AGENT_USER"
  validate_identifier "Nom du groupe partagé" "$SHARED_GROUP"
  validate_identifier "Nom du Distrobox" "$BOX_NAME"
  validate_identifier "Terminal graphique préféré" "$PREFERRED_TERMINAL"
  validate_image "$BOX_IMAGE"
  validate_wayland_mode "$WAYLAND_MODE"
  validate_shared_dir "$SHARED_DIR"
}

# À appeler avec "$@" : vérifie que l'option $1 est suivie de sa valeur.
require_value() {
  if [[ $# -lt 2 || -z "$2" ]]; then
    err "L'option $1 attend une valeur."
    exit 1
  fi
}

run_sudo() {
  sudo "$@"
}

require_not_root() {
  if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    err "Lance ce script avec ton utilisateur principal, pas directement en root. Le script utilisera sudo quand nécessaire."
    exit 1
  fi
}

ask_yes_no() {
  local prompt="$1"
  local default="${2:-y}"
  local answer suffix
  if [[ "$default" == "y" ]]; then suffix="[Y/n]"; else suffix="[y/N]"; fi
  while true; do
    read -r -p "$prompt $suffix " answer || true
    answer="${answer:-$default}"
    case "$answer" in
      y|Y|yes|YES|o|O|oui|OUI) return 0 ;;
      n|N|no|NO|non|NON) return 1 ;;
      *) echo "Réponds par y ou n." ;;
    esac
  done
}

ask_value() {
  local prompt="$1"
  local default="$2"
  local value
  read -r -p "$prompt [$default] : " value || true
  printf "%s" "${value:-$default}"
}

confirm_step() {
  local title="$1"
  local description="$2"
  bold "$title"
  printf "%s\n" "$description"
  ask_yes_no "Exécuter cette étape ?" "y"
}

range_conflicts() {
  local start="$1"
  local end=$((start + 65535))
  awk -F: -v s="$start" -v e="$end" '
    NF >= 3 {
      a=$2; b=$2+$3-1;
      if (s <= b && e >= a) found=1
    }
    END { exit found ? 0 : 1 }
  ' /etc/subuid /etc/subgid 2>/dev/null
}

pick_free_subid_start() {
  local start=2000000
  while range_conflicts "$start"; do
    start=$((start + 65536))
  done
  printf "%s" "$start"
}

set_default_setup_values() {
  MAIN_USER="${MAIN_USER:-${SUDO_USER:-${USER:-$(id -un)}}}"
  AGENT_USER="${AGENT_USER:-agent}"
  SHARED_GROUP="${SHARED_GROUP:-iawork}"
  SHARED_DIR="${SHARED_DIR:-/srv/ia-projets}"
  BOX_NAME="${BOX_NAME:-agent-ia}"
  BOX_IMAGE="${BOX_IMAGE:-docker.io/library/archlinux:latest}"
  WAYLAND_MODE="${WAYLAND_MODE:-restricted}"
  PREFERRED_TERMINAL="${PREFERRED_TERMINAL:-foot}"
  CONFIG_FILE="${CONFIG_FILE:-/etc/agent-ia-env.conf}"
}

# Reprend les valeurs d'une installation existante, à appeler avant set_default_setup_values.
# Priorité finale : options, puis variables d'environnement, puis configuration, puis défauts.
# AGENT_UID et AGENT_RUNTIME sont exclus : ils sont recalculés d'après l'utilisateur IA.
load_existing_setup_values() {
  local config_file="${CONFIG_FILE:-/etc/agent-ia-env.conf}" key value
  [[ -r "$config_file" ]] || return 0
  for key in MAIN_USER AGENT_USER SHARED_GROUP SHARED_DIR BOX_NAME BOX_IMAGE \
    WAYLAND_MODE WAYLAND_LEGACY_MOUNT PREFERRED_TERMINAL; do
    if [[ -n "${!key:-}" ]]; then continue; fi
    # Sous-shell : le fichier ne modifie aucune autre variable du script
    # shellcheck disable=SC1090
    value="$(source "$config_file" >/dev/null && printf "%s" "${!key:-}")"
    printf -v "$key" "%s" "$value"
  done
  # Avant la v2, le socket du compositeur était monté dans le conteneur à sa création
  if ! grep -q "^WAYLAND_MODE=" "$config_file"; then
    # shellcheck disable=SC1090
    WAYLAND_LEGACY_MOUNT="$(WAYLAND_SOURCE_SOCKET=""; source "$config_file" >/dev/null && printf "%s" "$WAYLAND_SOURCE_SOCKET")"
  fi
  info "Configuration existante reprise depuis $config_file."
}

load_config_or_defaults() {
  local config_file="${1:-${CONFIG_FILE:-/etc/agent-ia-env.conf}}"
  CONFIG_FILE="$config_file"
  if [[ -r "$config_file" ]]; then
    # shellcheck disable=SC1090
    source "$config_file"
  else
    set_default_setup_values
    AGENT_UID="${AGENT_UID:-}"
    AGENT_RUNTIME="${AGENT_RUNTIME:-}"
  fi
}

write_config_file() {
  local tmp config_file="${1:-${CONFIG_FILE:-/etc/agent-ia-env.conf}}"
  # L'ancien montage appartient au conteneur enregistré, pas à celui qui le remplace
  if [[ -r "$config_file" ]] && ! grep -qxF "BOX_NAME=\"$BOX_NAME\"" "$config_file"; then
    WAYLAND_LEGACY_MOUNT=""
  fi
  tmp="$(_make_temp)"
  cat > "$tmp" <<EOF_CONF
# Configuration générée par setup-agent-ia-env.sh
MAIN_USER="$MAIN_USER"
AGENT_USER="$AGENT_USER"
SHARED_GROUP="$SHARED_GROUP"
SHARED_DIR="$SHARED_DIR"
BOX_NAME="$BOX_NAME"
BOX_IMAGE="$BOX_IMAGE"
WAYLAND_MODE="$WAYLAND_MODE"
WAYLAND_LEGACY_MOUNT="${WAYLAND_LEGACY_MOUNT:-}"
AGENT_UID="$AGENT_UID"
AGENT_RUNTIME="$AGENT_RUNTIME"
PREFERRED_TERMINAL="${PREFERRED_TERMINAL:-foot}"
EOF_CONF
  run_sudo install -m 0644 "$tmp" "$config_file"
  rm -f "$tmp"
}

run_as_agent() {
  local agent_home
  agent_home="$(getent passwd "$AGENT_USER" | cut -d: -f6)"
  sudo -H -u "$AGENT_USER" env \
    XDG_RUNTIME_DIR="$AGENT_RUNTIME" \
    HOME="$agent_home" \
    USER="$AGENT_USER" \
    LOGNAME="$AGENT_USER" \
    SHELL=/bin/bash \
    "$@"
}

print_legacy_box_notice() {
  if [[ -z "${WAYLAND_LEGACY_MOUNT:-}" ]]; then return 0; fi
  info "Le conteneur $BOX_NAME monte encore le socket Wayland principal (création antérieure à la v2). Il fonctionne, sans accès à ce socket. Pour retirer le montage, voir docs/fr/mise-a-jour.md."
}

print_setup_summary() {
  bold "Résumé de la configuration"
  cat <<EOF_SUM
Utilisateur principal : $MAIN_USER
Utilisateur IA       : $AGENT_USER
Groupe partagé       : $SHARED_GROUP
Dossier partagé      : $SHARED_DIR
Distrobox            : $BOX_NAME
Image                : $BOX_IMAGE
Mode Wayland         : $WAYLAND_MODE
Terminal préféré     : $PREFERRED_TERMINAL
EOF_SUM
}

# Refuse un dossier partagé dont la modification ou la suppression récursive toucherait le système
# ou un home. Utilisé à l'installation comme à la désinstallation.
validate_shared_dir() {
  local value="$1" canon path home
  validate_path "Dossier partagé" "$value"
  canon="$(realpath -m -- "$value")"

  # Dossiers communs : interdits eux-mêmes, mais un sous-dossier dédié est accepté
  for path in / /home /media /mnt /opt /srv /tmp; do
    if [[ "$canon" == "$path" ]]; then
      err "Dossier partagé refusé : '$value' est un dossier commun du système. Choisis un sous-dossier dédié, par exemple /srv/ia-projets."
      exit 1
    fi
  done

  # Dossiers système : interdits avec tout leur contenu
  for path in /bin /boot /dev /efi /etc /lib /lib64 /proc /root /run /sbin /sys /usr /var; do
    if [[ "$canon/" == "$path/"* ]]; then
      err "Dossier partagé refusé : '$value' appartient au système ($path)."
      exit 1
    fi
  done

  # Homes de tous les comptes, y compris ceux des services (/srv/http) : ni dedans, ni au-dessus
  while IFS= read -r home; do
    [[ "$home" == /?* ]] || continue
    home="$(realpath -m -- "$home")"
    if [[ "$canon/" == "$home/"* || "$home/" == "$canon/"* ]]; then
      err "Dossier partagé refusé : '$value' recouvre le home d'un compte ($home)."
      exit 1
    fi
  done < <(getent passwd | cut -d: -f6 | sort -u
    printf "%s\n" "/home/${MAIN_USER:-root}" "/home/${AGENT_USER:-root}")
}

# Une suppression sans confirmation n'est permise que pour le dossier enregistré à l'installation.
validate_shared_dir_is_configured() {
  local value="$1" config_file="${CONFIG_FILE:-/etc/agent-ia-env.conf}" configured=""
  if [[ -r "$config_file" ]]; then
    # shellcheck disable=SC1090
    configured="$(SHARED_DIR=""; source "$config_file" >/dev/null && printf "%s" "$SHARED_DIR")"
  fi
  if [[ -z "$configured" || "$(realpath -m -- "$value")" != "$(realpath -m -- "$configured")" ]]; then
    err "Suppression refusée : '$value' n'est pas le dossier partagé enregistré dans $config_file. Supprime-le à la main si c'est voulu."
    exit 1
  fi
}

# --- FONCTIONS DE CONFIGURATION (SETUP) PARTAGÉES (DRY) ---

# Les arguments éventuels (--noconfirm) sont transmis à pacman.
setup_install_host_packages() {
  if ! command_exists pacman; then
    err "pacman introuvable. Ce script est prévu pour Arch Linux."
    exit 1
  fi
  run_sudo pacman -S --needed "$@" podman distrobox acl fuse-overlayfs slirp4netns passt python
}

# Complète les profils shell de l'utilisateur IA (umask 0002 et portail GTK).
# Tout est lu et écrit sous l'identité de l'agent, jamais en root : son home (0700) est illisible
# pour l'utilisateur principal, et l'agent pourrait y placer un lien symbolique vers un fichier système.
setup_configure_agent_profiles() {
  local agent_home portal_block
  agent_home="$(getent passwd "$AGENT_USER" 2>/dev/null | cut -d: -f6)"
  [[ -z "$agent_home" ]] && agent_home="/home/$AGENT_USER"

  portal_block="$(< "$_AGENT_WS_ROOT/lib/start-portal.sh")"

  # shellcheck disable=SC2016
  if ! run_sudo -H -u "$AGENT_USER" env HOME="$agent_home" bash -c '
    cd "$HOME" || exit 1
    umask 0022
    status=0

    # Ajoute le bloc $3 au fichier $1 si le motif $2 en est absent
    append_once() {
      if grep -qF -- "$2" "$1" 2>/dev/null; then return 0; fi
      # Terminer la dernière ligne si nécessaire
      if [[ -s "$1" && -n "$(tail -c 1 -- "$1")" ]]; then echo >> "$1" || return 1; fi
      printf "%s\n" "$3" >> "$1"
    }

    for file in .bashrc .profile .bash_profile; do
      append_once "$file" "umask 0002" "umask 0002" || status=1
    done
    for file in .bashrc .bash_profile; do
      append_once "$file" "xdg-desktop-portal-gtk" "$1" || status=1
    done
    exit "$status"
  ' bash "$portal_block"; then
    warn "Certains profils de $AGENT_USER n'ont pas pu être complétés dans $agent_home."
  fi
}

setup_ensure_agent_user() {
  if id "$AGENT_USER" >/dev/null 2>&1; then
    info "L'utilisateur $AGENT_USER existe déjà."
  else
    run_sudo useradd -m -s /bin/bash "$AGENT_USER"
    run_sudo passwd -l "$AGENT_USER" || true
  fi

  # Requis par run_as_agent ci-dessous, avant l'étape qui prépare le runtime
  AGENT_UID="$(id -u "$AGENT_USER")"
  AGENT_RUNTIME="/run/user/$AGENT_UID"

  setup_configure_agent_profiles

  setup_configure_git_sharing
}

# Dépôts partagés : écriture de groupe dans .git. Le réglage est global pour l'agent, dont tout le
# travail est partagé, mais limité au dossier partagé pour l'utilisateur principal.
setup_configure_git_sharing() {
  command_exists git || return 0
  run_as_agent git config --global core.sharedRepository group \
    || warn "core.sharedRepository n'a pas pu être configuré pour $AGENT_USER."

  run_sudo install -D -m 0644 "$_AGENT_WS_ROOT/lib/git-shared.conf" "$AGENT_WS_LIB_DIR/git-shared.conf"
  run_sudo -H -u "$MAIN_USER" git config --global \
    "includeIf.gitdir:${SHARED_DIR%/}/.path" "$AGENT_WS_LIB_DIR/git-shared.conf" \
    || warn "Le partage Git n'a pas pu être configuré pour $MAIN_USER."
}

setup_setup_shared_dir() {
  if getent group "$SHARED_GROUP" >/dev/null 2>&1; then
    info "Le groupe $SHARED_GROUP existe déjà."
  else
    run_sudo groupadd "$SHARED_GROUP"
  fi

  run_sudo usermod -aG "$SHARED_GROUP" "$MAIN_USER"
  run_sudo usermod -aG "$SHARED_GROUP" "$AGENT_USER"
  run_sudo mkdir -p "$SHARED_DIR"
  if ! run_sudo python3 -I "$_AGENT_WS_ROOT/lib/fix-shared-perms.py" "$SHARED_DIR" "$SHARED_GROUP"; then
    warn "Certaines permissions de $SHARED_DIR n'ont pas pu être corrigées (voir ci-dessus)."
  fi
}

setup_protect_main_home() {
  local main_home
  main_home="$(getent passwd "$MAIN_USER" 2>/dev/null | cut -d: -f6)"
  [[ -z "$main_home" ]] && main_home="/home/$MAIN_USER"
  run_sudo chmod 700 "$main_home"
  if sudo -H -u "$AGENT_USER" ls "$main_home" >/dev/null 2>&1; then
    err "$AGENT_USER peut encore lire $main_home après chmod 700."
    exit 1
  fi
}

setup_ensure_subids() {
  local start end

  if [[ -f /etc/subuid && -f /etc/subgid ]] && grep -q "^$AGENT_USER:" /etc/subuid && grep -q "^$AGENT_USER:" /etc/subgid; then
    info "Entrées SubUID/SubGID déjà présentes pour $AGENT_USER."
    return 0
  fi

  if [[ -f /etc/subuid ]]; then
    run_sudo sed -i "/^$AGENT_USER:/d" /etc/subuid
  fi
  if [[ -f /etc/subgid ]]; then
    run_sudo sed -i "/^$AGENT_USER:/d" /etc/subgid
  fi
  start="$(pick_free_subid_start)"
  end=$((start + 65535))
  run_sudo usermod --add-subuids "$start-$end" --add-subgids "$start-$end" "$AGENT_USER"
}

setup_prepare_agent_runtime() {
  local tries=0

  AGENT_UID="$(id -u "$AGENT_USER")"
  AGENT_RUNTIME="/run/user/$AGENT_UID"
  run_sudo loginctl enable-linger "$AGENT_USER"
  if [[ -d /run/systemd/system ]]; then
    run_sudo systemctl start "user@$AGENT_UID.service" 2>/dev/null || true
  fi

  while [[ ! -d "$AGENT_RUNTIME" ]] && (( tries < 20 )); do
    sleep 0.5
    tries=$((tries + 1))
  done

  if [[ ! -d "$AGENT_RUNTIME" ]]; then
    err "$AGENT_RUNTIME n'existe pas après enable-linger. Arrêt."
    exit 1
  fi
}

agent_box_exists() {
  grep -qE "(^|[[:space:]])$BOX_NAME($|[[:space:]])" <<< "$(run_as_agent distrobox list 2>/dev/null)"
}

setup_create_distrobox() {
  local recreate="${1:-0}"
  if agent_box_exists; then
    if [[ "$recreate" -eq 1 ]]; then
      info "Suppression du Distrobox existant $BOX_NAME..."
      run_as_agent distrobox rm -f -Y "$BOX_NAME"
    else
      info "Le Distrobox $BOX_NAME existe déjà. Création ignorée."
      return 0
    fi
  fi

  run_as_agent distrobox create --yes --name "$BOX_NAME" \
    --image "$BOX_IMAGE" \
    --volume "$SHARED_DIR:/Projets:rw" \
    --init-hooks "echo 'umask 0002' > /etc/profile.d/00-agent-umask.sh"

  # Le nouveau conteneur ne monte plus le socket du compositeur
  if [[ -n "${WAYLAND_LEGACY_MOUNT:-}" ]]; then
    WAYLAND_LEGACY_MOUNT=""
    write_config_file
  fi
}

setup_install_launchers() {
  local file
  command_exists python3 || { err "python3 est nécessaire aux lanceurs."; exit 1; }
  for file in VERSION banner.txt common.sh start-portal.sh fix-shared-perms.py wayland-sandbox.py git-shared.conf; do
    run_sudo install -D -m 0644 "$_AGENT_WS_ROOT/lib/$file" "$AGENT_WS_LIB_DIR/$file"
  done
  for file in "${AGENT_WS_LAUNCHERS[@]}"; do
    run_sudo install -D -m 0755 "$_AGENT_WS_ROOT/launchers/$file" "/usr/local/bin/$file"
  done
}

# --- FONCTIONS DE DÉSINSTALLATION (UNINSTALL) PARTAGÉES ---

uninstall_prepare_runtime() {
  if ! id "$AGENT_USER" >/dev/null 2>&1; then
    warn "L'utilisateur $AGENT_USER n'existe pas. Certaines étapes seront ignorées."
    return 0
  fi

  AGENT_UID="$(id -u "$AGENT_USER")"
  AGENT_RUNTIME="/run/user/$AGENT_UID"
  if [[ ! -d "$AGENT_RUNTIME" ]]; then
    if [[ -d /run/systemd/system ]]; then
      run_sudo systemctl start "user@$AGENT_UID.service" 2>/dev/null || true
      local tries=0
      while [[ ! -d "$AGENT_RUNTIME" ]] && (( tries < 20 )); do
        sleep 0.1
        tries=$((tries + 1))
      done
    fi
    if [[ ! -d "$AGENT_RUNTIME" ]]; then
      run_sudo install -d -m 700 -o "$AGENT_USER" -g "$AGENT_USER" "$AGENT_RUNTIME" || true
    fi
  fi
}

uninstall_disable_linger() {
  run_sudo loginctl disable-linger "$AGENT_USER" || true
}

# Arrête tous les processus de l'agent et attend leur fin : userdel échoue s'il en reste un.
uninstall_terminate_agent_user() {
  local signal tries
  run_sudo loginctl terminate-user "$AGENT_USER" 2>/dev/null || true
  for signal in TERM KILL; do
    run_sudo pkill "-$signal" -u "$AGENT_USER" || true
    for (( tries = 0; tries < 50; tries++ )); do
      if ! pgrep -u "$AGENT_USER" >/dev/null; then return 0; fi
      sleep 0.1
    done
  done
  err "Des processus de $AGENT_USER sont toujours actifs."
  return 1
}

uninstall_remove_distrobox() {
  run_as_agent distrobox stop -Y "$BOX_NAME" || true
  run_as_agent distrobox rm -f -Y "$BOX_NAME" || true
}

uninstall_remove_launchers() {
  run_sudo rm -rf -- "$AGENT_WS_LIB_DIR"
  if command_exists git && [[ -n "${MAIN_USER:-}" ]]; then
    run_sudo -H -u "$MAIN_USER" git config --global \
      --remove-section "includeIf.gitdir:${SHARED_DIR%/}/" 2>/dev/null || true
  fi
  run_sudo rm -f "${AGENT_WS_LAUNCHERS[@]/#//usr/local/bin/}"
}

uninstall_remove_wayland_access() {
  local pid_file pid socket
  # Le processus qui maintient le socket restreint appartient à l'utilisateur principal
  for pid_file in "$AGENT_WS_RUN_DIR"/*.pid; do
    [[ -r "$pid_file" ]] || continue
    pid="$(< "$pid_file")"
    # Le PID a pu être réattribué si le processus a été tué brutalement
    if grep -qs "wayland-sandbox.py" "/proc/$pid/cmdline"; then kill "$pid" || true; fi
  done
  run_sudo rm -rf -- "$AGENT_WS_RUN_DIR"

  if [[ -z "${XDG_RUNTIME_DIR:-}" ]] || ! id "$AGENT_USER" >/dev/null 2>&1; then return 0; fi
  for socket in "$XDG_RUNTIME_DIR" "$XDG_RUNTIME_DIR"/wayland-*; do
    if [[ -d "$socket" || -S "$socket" ]]; then
      run_sudo setfacl -x "u:$AGENT_USER" "$socket" 2>/dev/null || true
    fi
  done
}

uninstall_remove_config() {
  local cfg="${CONFIG_FILE:-/etc/agent-ia-env.conf}"
  run_sudo rm -f "$cfg"
}

uninstall_remove_shared_dir() {
  run_sudo rm -rf --one-file-system "$SHARED_DIR"
}

uninstall_remove_agent_user() {
  uninstall_disable_linger
  uninstall_terminate_agent_user
  run_sudo userdel -r "$AGENT_USER"
}

uninstall_remove_agent_runtime() {
  if [[ -n "${AGENT_RUNTIME:-}" ]]; then
    run_sudo rm -rf --one-file-system "$AGENT_RUNTIME" || true
  fi
}

uninstall_remove_subids() {
  if [[ -f /etc/subuid ]]; then
    run_sudo sed -i "/^$AGENT_USER:/d" /etc/subuid
  fi
  if [[ -f /etc/subgid ]]; then
    run_sudo sed -i "/^$AGENT_USER:/d" /etc/subgid
  fi
}

uninstall_remove_group() {
  if getent group "$SHARED_GROUP" >/dev/null 2>&1; then
    run_sudo groupdel "$SHARED_GROUP" || true
  fi
}

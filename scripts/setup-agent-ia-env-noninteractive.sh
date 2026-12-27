#!/usr/bin/env bash
set -Eeuo pipefail

trap 'printf "\n[ERREUR] %s, ligne %s. La configuration non interactive a été interrompue.\n" "${BASH_SOURCE[0]##*/}" "$LINENO" >&2' ERR

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib-agent-ia-env.sh"

INSTALL_HOST_PACKAGES=1
SETUP_AGENT_USER=1
SETUP_SHARED_DIR=1
PROTECT_MAIN_HOME=1
ENSURE_SUBIDS=1
PREPARE_AGENT_RUNTIME=1
CREATE_DISTROBOX=1
INSTALL_LAUNCHERS=1
CONFIGURE_HOST=1
PASSWORDLESS=""
RECREATE_BOX=0

usage() {
  cat <<'EOF'
Usage: setup-agent-ia-env-noninteractive.sh [options]

Options:
  --main-user NAME
  --agent-user NAME
  --shared-group NAME
  --shared-dir PATH
  --box-name NAME
  --box-image IMAGE
  --wayland-mode MODE  restricted (défaut) : affichage filtré par le compositeur
                       direct : accès complet, si security-context-v1 est absent
  --preferred-terminal NAME
  --cpu-weight N       Priorité processeur de l'agent, 50 par défaut (100 : normale)
  --memory-high VALEUR Mémoire au-delà de laquelle l'agent est ralenti, 75% par défaut
                       (8G, 50%, ou infinity pour aucune limite)
  --passwordless       Autorise l'accès au compte de l'agent sans mot de passe
  --no-passwordless    Retire cette autorisation
  --recreate-box
  --update             Met à jour les lanceurs, umask 0002 et la config sur une installation existante
  --launchers-only     Installe ou met à jour uniquement les lanceurs
  --skip-host-packages
  --skip-agent-user
  --skip-shared-dir
  --skip-protect-home
  --skip-subids
  --skip-agent-runtime
  --skip-distrobox
  --skip-launchers
  --skip-host-config   Ne configure ni le dossier du socket ni les limites de ressources
  --help
EOF
}

# shellcheck disable=SC2034
parse_args() {
  load_existing_setup_values
  set_default_setup_values
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --main-user) require_value "$@"; MAIN_USER="$2"; shift 2 ;;
      --agent-user) require_value "$@"; AGENT_USER="$2"; shift 2 ;;
      --shared-group) require_value "$@"; SHARED_GROUP="$2"; shift 2 ;;
      --shared-dir) require_value "$@"; SHARED_DIR="$2"; shift 2 ;;
      --box-name) require_value "$@"; BOX_NAME="$2"; shift 2 ;;
      --box-image) require_value "$@"; BOX_IMAGE="$2"; shift 2 ;;
      --wayland-mode) require_value "$@"; WAYLAND_MODE="$2"; shift 2 ;;
      --preferred-terminal) require_value "$@"; PREFERRED_TERMINAL="$2"; shift 2 ;;
      --cpu-weight) require_value "$@"; AGENT_CPU_WEIGHT="$2"; shift 2 ;;
      --memory-high) require_value "$@"; AGENT_MEMORY_HIGH="$2"; shift 2 ;;
      --passwordless) PASSWORDLESS=1; shift ;;
      --no-passwordless) PASSWORDLESS=0; shift ;;
      --recreate-box) RECREATE_BOX=1; shift ;;
      --update)
        INSTALL_HOST_PACKAGES=0
        SETUP_AGENT_USER=1
        SETUP_SHARED_DIR=0
        PROTECT_MAIN_HOME=0
        ENSURE_SUBIDS=0
        PREPARE_AGENT_RUNTIME=0
        CREATE_DISTROBOX=0
        INSTALL_LAUNCHERS=1
        shift
        ;;
      --launchers-only)
        INSTALL_HOST_PACKAGES=0
        SETUP_AGENT_USER=0
        SETUP_SHARED_DIR=0
        PROTECT_MAIN_HOME=0
        ENSURE_SUBIDS=0
        PREPARE_AGENT_RUNTIME=0
        CREATE_DISTROBOX=0
        CONFIGURE_HOST=0
        INSTALL_LAUNCHERS=1
        shift
        ;;
      --skip-host-packages) INSTALL_HOST_PACKAGES=0; shift ;;
      --skip-agent-user) SETUP_AGENT_USER=0; shift ;;
      --skip-shared-dir) SETUP_SHARED_DIR=0; shift ;;
      --skip-protect-home) PROTECT_MAIN_HOME=0; shift ;;
      --skip-subids) ENSURE_SUBIDS=0; shift ;;
      --skip-agent-runtime) PREPARE_AGENT_RUNTIME=0; shift ;;
      # Options des versions 0.x, sans objet depuis la v2
      --wayland-alias) require_value "$@"; warn "$1 est ignorée : le socket n'est plus monté dans le conteneur."; shift 2 ;;
      --skip-wayland-acl) warn "$1 est ignorée : l'accès est accordé par les lanceurs."; shift ;;
      --skip-distrobox) CREATE_DISTROBOX=0; shift ;;
      --skip-launchers) INSTALL_LAUNCHERS=0; shift ;;
      --skip-host-config) CONFIGURE_HOST=0; shift ;;
      --help) usage; exit 0 ;;
      *) err "Option inconnue : $1"; usage; exit 1 ;;
    esac
  done
}

run_step() {
  local enabled="$1" label="$2" fn="$3"
  if [[ "$enabled" -eq 1 ]]; then
    info "$label"
    "$fn"
  else
    info "Étape ignorée : $label"
  fi
}

step_install_host_packages() { setup_install_host_packages --noconfirm; }
step_create_distrobox_noninteractive() {
  setup_create_distrobox "$RECREATE_BOX"
}

main() {
  require_not_root
  parse_args "$@"
  validate_setup_values

  if ! command_exists "$PREFERRED_TERMINAL"; then
    warn "Le terminal graphique '$PREFERRED_TERMINAL' n'est pas installé sur l'hôte."
  fi

  print_agent_ws_banner
  info "Démarrage de l'installation non interactive."
  print_setup_summary

  run_step "$INSTALL_HOST_PACKAGES" "Paquets hôte" step_install_host_packages
  run_step "$SETUP_AGENT_USER" "Utilisateur IA" setup_ensure_agent_user
  run_step "$SETUP_SHARED_DIR" "Groupe et dossier partagé" setup_setup_shared_dir
  run_step "$PROTECT_MAIN_HOME" "Protection du home principal" setup_protect_main_home
  run_step "$ENSURE_SUBIDS" "Vérification SubUID/SubGID de l'utilisateur IA" setup_ensure_subids

  if [[ "$PREPARE_AGENT_RUNTIME" -eq 1 ]]; then
    run_step 1 "Runtime agent via linger" setup_prepare_agent_runtime
  else
    AGENT_UID="$(id -u "$AGENT_USER")"
    AGENT_RUNTIME="/run/user/$AGENT_UID"
    info "Étape ignorée : Runtime agent via linger"
  fi

  write_config_file
  run_step "$CONFIGURE_HOST" "Dossier du socket et limites de ressources" setup_configure_host
  if [[ -n "$PASSWORDLESS" ]]; then setup_configure_sudo "$PASSWORDLESS"; fi
  run_step "$CREATE_DISTROBOX" "Création du Distrobox" step_create_distrobox_noninteractive
  run_step "$INSTALL_LAUNCHERS" "Installation des lanceurs" setup_install_launchers

  print_legacy_box_notice
  info "Configuration non interactive terminée."
}

main "$@"

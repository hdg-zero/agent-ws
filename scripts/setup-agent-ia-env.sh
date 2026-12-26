#!/usr/bin/env bash
set -Eeuo pipefail

trap 'printf "\n[ERREUR] %s, ligne %s. La configuration a été interrompue.\n" "${BASH_SOURCE[0]##*/}" "$LINENO" >&2' ERR

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib-agent-ia-env.sh"

_AGENT_IA_WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$_AGENT_IA_WORK_DIR"' EXIT

step_create_distrobox_interactive() {
  local recreate=0
  if agent_box_exists; then
    warn "Le Distrobox $BOX_NAME existe déjà. Le recréer supprime les paquets qui y sont installés."
    if ! ask_yes_no "Le supprimer et le recréer ?" "n"; then return 0; fi
    recreate=1
  fi
  setup_create_distrobox "$recreate"
}

main() {
  require_not_root
  load_existing_setup_values
  set_default_setup_values

  print_agent_ws_banner
  bold "Installation interactive de l'environnement IA isolé"
  echo "Ce script reproduit le process manuel validé : utilisateur agent, SubUID/SubGID valides, runtime systemd réel, puis création Distrobox."

  AGENT_USER="$(ask_value "Nom de l'utilisateur IA" "$AGENT_USER")"
  validate_identifier "Nom d'utilisateur IA" "$AGENT_USER"
  SHARED_GROUP="$(ask_value "Nom du groupe partagé" "$SHARED_GROUP")"
  validate_identifier "Nom du groupe partagé" "$SHARED_GROUP"
  SHARED_DIR="$(ask_value "Dossier partagé projets" "$SHARED_DIR")"
  validate_shared_dir "$SHARED_DIR"
  BOX_NAME="$(ask_value "Nom du Distrobox" "$BOX_NAME")"
  validate_identifier "Nom du Distrobox" "$BOX_NAME"
  BOX_IMAGE="$(ask_value "Image OCI du Distrobox" "$BOX_IMAGE")"

  # Détection automatique des terminaux graphiques installés sur l'hôte
  local detected_terms=()
  for t in foot alacritty kitty gnome-terminal konsole xfce4-terminal; do
    if command_exists "$t"; then
      detected_terms+=("$t")
    fi
  done

  # Une valeur déjà configurée reste proposée, même si un autre terminal est détecté
  if ! command_exists "$PREFERRED_TERMINAL" && [[ ${#detected_terms[@]} -gt 0 ]]; then
    PREFERRED_TERMINAL="${detected_terms[0]}"
  fi
  PREFERRED_TERMINAL="$(ask_value "Terminal graphique préféré pour agent-shell" "$PREFERRED_TERMINAL")"
  validate_setup_values

  if ! command_exists "$PREFERRED_TERMINAL"; then
    warn "Le terminal graphique '$PREFERRED_TERMINAL' n'est pas installé sur l'hôte."
  fi

  print_setup_summary
  ask_yes_no "Continuer avec cette configuration ?" "y" || exit 0

  if confirm_step "1. Paquets hôte" "Installe podman, distrobox, acl, fuse-overlayfs, slirp4netns, passt et python."; then
    # shellcheck disable=SC2119
    setup_install_host_packages
  fi

  if confirm_step "2. Utilisateur IA" "Crée $AGENT_USER si nécessaire et verrouille son mot de passe."; then
    setup_ensure_agent_user
  fi

  if confirm_step "3. Groupe et dossier partagé" "Configure $SHARED_GROUP et $SHARED_DIR comme dans le process manuel."; then
    setup_setup_shared_dir
  fi

  if confirm_step "4. Protection du home principal" "Applique chmod 700 sur le home de $MAIN_USER et vérifie que $AGENT_USER ne peut pas le lire."; then
    setup_protect_main_home
  fi

  if confirm_step "5. Vérification SubUID/SubGID pour $AGENT_USER" "Vérifie que $AGENT_USER possède une plage /etc/subuid et /etc/subgid. Si elle manque, une plage libre est ajoutée."; then
    setup_ensure_subids
  fi

  if confirm_step "6. Runtime agent via linger" "Active le linger et attend le runtime réel /run/user/<uid-agent>."; then
    setup_prepare_agent_runtime
  else
    AGENT_UID="$(id -u "$AGENT_USER")"
    AGENT_RUNTIME="/run/user/$AGENT_UID"
  fi

  write_config_file

  if confirm_step "7. Création du Distrobox" "Crée $BOX_NAME comme $AGENT_USER avec $SHARED_DIR monté dans /Projets."; then
    step_create_distrobox_interactive
  fi

  if confirm_step "8. Lanceurs" "Installe agent-ia-enter, agent-shell, agent-run, ai, agent-fix-perms et agent-stop."; then
    setup_install_launchers
  fi

  print_legacy_box_notice
  bold "Installation terminée"
  cat <<EOF_DONE

Commandes utiles :

  agent-ia-enter
  agent-shell
  agent-run <commande>
  ai <commande>
  ai --fix-perms
  agent-fix-perms
  agent-stop

Dans le Distrobox :

  cd /Projets
EOF_DONE
}

main "$@"

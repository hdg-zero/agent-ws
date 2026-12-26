#!/usr/bin/env bash
set -Eeuo pipefail

trap 'printf "\n[ERREUR] %s, ligne %s. La désinstallation a été interrompue.\n" "${BASH_SOURCE[0]##*/}" "$LINENO" >&2' ERR

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib-agent-ia-env.sh"

CONFIG_FILE="/etc/agent-ia-env.conf"

main() {
  require_not_root
  load_config_or_defaults "$CONFIG_FILE"

  print_agent_ws_banner
  bold "Désinstallation interactive de l'environnement IA"
  AGENT_USER="$(ask_value "Utilisateur IA" "$AGENT_USER")"
  validate_identifier "Utilisateur IA" "$AGENT_USER"
  SHARED_GROUP="$(ask_value "Groupe partagé" "$SHARED_GROUP")"
  validate_identifier "Groupe partagé" "$SHARED_GROUP"
  SHARED_DIR="$(ask_value "Dossier partagé projets" "$SHARED_DIR")"
  validate_path "Dossier partagé" "$SHARED_DIR"
  BOX_NAME="$(ask_value "Nom du Distrobox" "$BOX_NAME")"
  validate_identifier "Nom du Distrobox" "$BOX_NAME"

  uninstall_prepare_runtime

  cat <<EOF

Configuration ciblée :
  Utilisateur IA  : $AGENT_USER
  Groupe partagé  : $SHARED_GROUP
  Dossier partagé : $SHARED_DIR
  Distrobox       : $BOX_NAME
  Config          : $CONFIG_FILE
EOF

  ask_yes_no "Continuer la désinstallation ?" "n" || exit 0

  if id "$AGENT_USER" >/dev/null 2>&1; then
    if ask_yes_no "Arrêter et supprimer le Distrobox $BOX_NAME de $AGENT_USER ?" "y"; then
      uninstall_remove_distrobox
    fi
  fi

  if ask_yes_no "Retirer l'accès de $AGENT_USER à l'affichage Wayland ?" "y"; then
    uninstall_remove_wayland_access
  fi

  if id "$AGENT_USER" >/dev/null 2>&1; then
    if ask_yes_no "Désactiver le linger systemd pour $AGENT_USER ?" "y"; then
      uninstall_disable_linger
    fi

    if ask_yes_no "Arrêter les sessions et processus de $AGENT_USER ?" "y"; then
      uninstall_terminate_agent_user
    fi

    if ask_yes_no "Supprimer l'utilisateur $AGENT_USER et son home /home/$AGENT_USER ?" "n"; then
      warn "Cette action supprime /home/$AGENT_USER, y compris caches, configs, tokens et outils installés."
      if ask_yes_no "Confirmer userdel -r $AGENT_USER ?" "n"; then
        uninstall_remove_agent_user
        uninstall_remove_agent_runtime
        if ask_yes_no "Supprimer les entrées $AGENT_USER dans /etc/subuid et /etc/subgid ?" "y"; then
          uninstall_remove_subids
        fi
      fi
    fi
  fi

  if ask_yes_no "Supprimer les lanceurs /usr/local/bin/agent-ia-enter, /usr/local/bin/agent-shell, /usr/local/bin/agent-run, /usr/local/bin/ai, /usr/local/bin/agent-fix-perms et /usr/local/bin/agent-stop ?" "y"; then
    uninstall_remove_launchers
  fi

  if [[ -d "$SHARED_DIR" ]]; then
    warn "Le dossier partagé peut contenir des projets importants."
    if ask_yes_no "Supprimer définitivement $SHARED_DIR et tout son contenu ?" "n"; then
      read -r -p "Pour confirmer, tape exactement le chemin à supprimer : " confirm_path
      if [[ "$confirm_path" == "$SHARED_DIR" ]]; then
        validate_shared_dir "$SHARED_DIR"
        uninstall_remove_shared_dir
      else
        warn "Chemin non confirmé. Suppression du dossier partagé ignorée."
      fi
    fi
  fi

  if getent group "$SHARED_GROUP" >/dev/null 2>&1; then
    warn "Groupe $SHARED_GROUP, membres actuels : $(getent group "$SHARED_GROUP" | awk -F: '{print $4}')"
    if ask_yes_no "Supprimer le groupe $SHARED_GROUP ?" "n"; then
      uninstall_remove_group
    fi
  fi

  # En dernier : après un échec, le script peut être relancé avec les mêmes valeurs
  if [[ -f "$CONFIG_FILE" ]]; then
    if ask_yes_no "Supprimer $CONFIG_FILE ?" "y"; then
      uninstall_remove_config
    fi
  fi

  bold "Désinstallation terminée"
  cat <<EOF

À vérifier manuellement si besoin :

  getent passwd $AGENT_USER
  getent group $SHARED_GROUP
  ls -ld $SHARED_DIR
  ls -l /usr/local/bin/agent-ia-enter /usr/local/bin/agent-shell /usr/local/bin/agent-run /usr/local/bin/ai /usr/local/bin/agent-fix-perms /usr/local/bin/agent-stop

Les paquets hôte podman, distrobox et acl ne sont pas désinstallés automatiquement, car ils peuvent être utilisés par autre chose.
EOF
}

main "$@"

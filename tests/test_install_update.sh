#!/usr/bin/env bash
# Installation et mise à jour : exécution réelle dans un environnement isolé (voir lib-isolated.sh).
#
# Usage : tests/test_install_update.sh [racine-du-dépôt]
set -Eeuo pipefail

# shellcheck disable=SC1091
source "$(dirname -- "${BASH_SOURCE[0]}")/lib-isolated.sh" "$@"

NONINT="$S/setup-agent-ia-env-noninteractive.sh"

echo "=== 1. Installation interactive avec les réponses par défaut ==="
# Entrée vide : chaque question reçoit sa réponse par défaut
run env AGENT_USER="$BOT" "$S/setup-agent-ia-env.sh"
check "L'installation interactive se termine (code $RC)" test "$RC" -eq 0
check "La configuration est écrite" test -s "$CONF"
check "Les lanceurs sont installés" test -x /usr/local/bin/agent-ia-enter
reset_env

echo "=== 2. Conservation de la configuration ==="
run "$NONINT" --agent-user "$BOT" --shared-group awsgrp --shared-dir /srv/perso \
  --box-name mybox --box-image example.org/img:1 --wayland-mode direct --preferred-terminal kitty
check "Installation initiale personnalisée" test "$RC" -eq 0
sed -i 's|^WAYLAND_LEGACY_MOUNT=.*|WAYLAND_LEGACY_MOUNT="/run/user/4242/wayland-1"|' "$CONF"
cp "$CONF" /tmp/conf.ref
for mode in --launchers-only --update; do
  cp /tmp/conf.ref "$CONF"
  run "$NONINT" "$mode"
  check "$mode réussit" test "$RC" -eq 0
  check "$mode laisse la configuration identique" cmp /tmp/conf.ref "$CONF"
done
run "$NONINT" --launchers-only --box-name autrebox
check "Une option explicite reste prioritaire" conf_is BOX_NAME autrebox
check "Les autres valeurs sont conservées" conf_is WAYLAND_MODE direct
run env BOX_NAME=envbox "$NONINT" --launchers-only
check "Une variable d'environnement prime sur la configuration" conf_is BOX_NAME envbox
cp /tmp/conf.ref "$CONF"
run "$S/setup-agent-ia-env.sh"
check "L'installation interactive aboutit sur une configuration existante" test "$RC" -eq 0
check "L'installation interactive propose les valeurs existantes" conf_is SHARED_DIR /srv/perso

# Configuration écrite par une version 0.x
sed '/^WAYLAND_/d' /tmp/conf.ref > "$CONF"
printf 'WAYLAND_ALIAS="wayland-perso"\nWAYLAND_SOURCE_SOCKET="/run/user/4242/wayland-1"\nWAYLAND_AVAILABLE="1"\n' >> "$CONF"
run "$NONINT" --launchers-only --wayland-alias ancien
check "Une option 0.x sans objet est acceptée" test "$RC" -eq 0
check "Migration 0.x : mode restreint par défaut" conf_is WAYLAND_MODE restricted
check "Migration 0.x : ancien montage mémorisé" conf_is WAYLAND_LEGACY_MOUNT /run/user/4242/wayland-1
check "Migration 0.x : le montage restant est signalé" grep -q "monte encore le socket" /tmp/out
cp "$CONF" /tmp/conf.migree
run "$NONINT" --update --box-name nouvelle-boite
check "Un autre conteneur n'hérite pas de l'ancien montage" conf_is WAYLAND_LEGACY_MOUNT ""
cp /tmp/conf.migree "$CONF"
run "$NONINT" --recreate-box
check "Un conteneur recréé n'utilise plus l'ancien montage" conf_is WAYLAND_LEGACY_MOUNT ""
run "$NONINT" --box-image 'x"; touch /tmp/injection; "'
check "Une image invalide est refusée" test "$RC" -ne 0
run "$NONINT" --agent-user
check "Une option sans valeur est expliquée" grep -q "attend une valeur" /tmp/out
reset_env

echo "=== 3. Conservation des profils de l'utilisateur IA ==="
run "$NONINT" --agent-user "$BOT"
check "Le home de l'agent est privé (0700)" test "$(stat -c %a "/home/$BOT")" -eq 700
for f in .bashrc .bash_profile; do
  check "$f garde le contenu de /etc/skel" starts_with "/etc/skel/$f" "/home/$BOT/$f"
  check "$f contient le portail GTK" grep -q xdg-desktop-portal-gtk "/home/$BOT/$f"
done
as_bot bash -c 'printf "export REGLAGE=1" >> ~/.bashrc; printf "export REGLAGE=1" >> ~/.profile'
run "$NONINT" --update --agent-user "$BOT"
check "--update réussit" test "$RC" -eq 0
for f in .bashrc .profile; do
  check "$f garde les réglages personnels" count_is 1 "export REGLAGE=1" "/home/$BOT/$f"
done
for f in .bashrc .profile .bash_profile; do
  check "$f contient umask 0002 une seule fois" count_is 1 "umask 0002" "/home/$BOT/$f"
  check "$f appartient à l'agent" test "$(stat -c %U "/home/$BOT/$f")" = "$BOT"
done
as_bot bash -c 'printf "export SANS_FIN=1" > ~/.profile'
run "$NONINT" --update --agent-user "$BOT"
check "Un profil sans saut de ligne final reste valide" count_is 1 "export SANS_FIN=1" "/home/$BOT/.profile"

echo "=== 4. Liens symboliques posés par l'agent ==="
for f in .profile .bashrc; do
  # 0700 puis 0755 : le compte principal voit ou non les fichiers du home
  for mode in 700 755; do
    rm -f /etc/victime /etc/profile.d/pirate.sh
    echo "contenu root" > /etc/victime
    chmod 600 /etc/victime
    as_bot ln -sf /etc/victime "/home/$BOT/$f"
    as_bot ln -sf /etc/profile.d/pirate.sh "/home/$BOT/.bash_profile"
    chmod "$mode" "/home/$BOT"
    run "$NONINT" --update --agent-user "$BOT"
    check "$f ($mode) : la mise à jour aboutit" test "$RC" -eq 0
    check "$f ($mode) : fichier root inchangé" test "$(cat /etc/victime)" = "contenu root"
    check "$f ($mode) : propriétaire root conservé" test "$(stat -c %U /etc/victime)" = root
    check "$f ($mode) : aucun fichier créé dans /etc" test ! -e /etc/profile.d/pirate.sh
  done
  as_bot rm -f "/home/$BOT/$f"
done

finish

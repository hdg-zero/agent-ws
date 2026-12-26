#!/usr/bin/env bash
# Tests d'exécution réelle de l'installation et de la mise à jour.
#
# Les scripts sont lancés avec de vrais comptes, sudo et permissions, dans un espace de noms
# privé (montages et PID) où /etc est une copie et où /home, /srv, /usr/local/bin, etc. sont
# des tmpfs. Rien n'est écrit sur le système réel. pacman, systemctl, loginctl et distrobox
# sont simulés.
#
# Usage : tests/test_install_update.sh [dossier-des-scripts]
set -Eeuo pipefail

SELF="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/$(basename -- "${BASH_SOURCE[0]}")"

if [[ "${1:-}" != "--inside" ]]; then
  SCRIPTS_SRC="${1:-$(dirname -- "$SELF")/../scripts}"
  # Copie préalable : root dans un conteneur rootless ne lit pas forcément le dépôt partagé.
  STAGE="$(mktemp -d)"
  trap 'rm -rf "$STAGE"' EXIT
  mkdir "$STAGE/scripts"
  cp "$SCRIPTS_SRC"/*.sh "$STAGE/scripts/"
  cp "$SELF" "$STAGE/test.sh"
  sudo unshare --mount --pid --fork --mount-proc \
    bash "$STAGE/test.sh" --inside "$STAGE" "$(readlink /proc/self/ns/mnt)"
  exit
fi

# --- À partir d'ici : root dans l'espace de noms privé ---
STAGE="$2"
if [[ $$ -ne 1 || "$(readlink /proc/self/ns/mnt)" == "$3" ]]; then
  echo "Refus : ce mode ne doit être lancé que dans l'espace de noms isolé." >&2
  exit 1
fi

mount --make-rprivate /
mount -t tmpfs -o mode=755 tmpfs /mnt
cp -R "$STAGE/scripts" /mnt/scripts
cp -a /etc /mnt/etc
chmod -R a+rX /mnt/scripts
mount --bind /mnt/etc /etc
for dir in /home /srv /usr/local/bin /usr/local/sbin /run/user /run/host /run/dbus \
  /var/log /var/lib /var/spool/mail /Projets /tmp; do
  if [[ -d "$dir" ]]; then mount -t tmpfs -o mode=755 tmpfs "$dir"; fi
done
chmod 1777 /tmp
cd /

CONF=/etc/agent-ia-env.conf
S=/mnt/scripts
MAIN=awsmain
BOT=awsagent
rm -f "$CONF"
export PATH=/usr/local/sbin:/usr/local/bin:/usr/bin:/usr/sbin

# sudo sans mot de passe ni pam_systemd : aucun échange avec le logind réel
printf 'Defaults secure_path="%s"\nroot ALL=(ALL) NOPASSWD: ALL\n%s ALL=(ALL) NOPASSWD: ALL\n' "$PATH" "$MAIN" > /etc/sudoers
chmod 440 /etc/sudoers
for pam in sudo sudo-i; do
  printf 'auth sufficient pam_permit.so\naccount sufficient pam_permit.so\nsession required pam_permit.so\n' > "/etc/pam.d/$pam"
done

printf '#!/bin/bash\nexit 0\n' > /usr/local/sbin/pacman
cp /usr/local/sbin/pacman /usr/local/sbin/systemctl
cp /usr/local/sbin/pacman /usr/local/sbin/distrobox
cat > /usr/local/sbin/loginctl <<'EOF_MOCK'
#!/bin/bash
if [[ "$1" == enable-linger ]]; then install -d -m 700 -o "$2" "/run/user/$(id -u "$2")"; fi
EOF_MOCK
chmod 755 /usr/local/sbin/*
useradd -m "$MAIN"

FAILED=0
check() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "✓ $desc"
  else
    echo "❌ $desc" >&2
    FAILED=$((FAILED + 1))
  fi
}
starts_with() { cmp -n "$(stat -c %s "$1")" "$1" "$2"; }
count_is() { [[ "$(grep -cxF -- "$2" "$3")" -eq "$1" ]]; }
conf_is() { grep -qxF "$1=\"$2\"" "$CONF"; }
as_main() {
  setpriv --reuid="$MAIN" --regid="$MAIN" --init-groups \
    env -i HOME="/home/$MAIN" USER="$MAIN" LOGNAME="$MAIN" PATH="$PATH" LC_ALL=C.UTF-8 "$@"
}
as_bot() { setpriv --reuid="$BOT" --regid="$BOT" --init-groups env HOME="/home/$BOT" "$@"; }
run() {
  RC=0
  as_main "$@" >/tmp/out 2>&1 </dev/null || RC=$?
}
reset_env() {
  userdel -r "$BOT" >/dev/null 2>&1 || true
  rm -f "$CONF" /usr/local/bin/*
}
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
  --box-name mybox --box-image example.org/img:1 --wayland-alias wayland-perso --preferred-terminal kitty
check "Installation initiale personnalisée" test "$RC" -eq 0
sed -i 's|^WAYLAND_SOURCE_SOCKET=.*|WAYLAND_SOURCE_SOCKET="/run/user/4242/wayland-1"|; s|^WAYLAND_AVAILABLE=.*|WAYLAND_AVAILABLE="1"|' "$CONF"
cp "$CONF" /tmp/conf.ref
for mode in --launchers-only --update; do
  cp /tmp/conf.ref "$CONF"
  run "$NONINT" "$mode"
  check "$mode réussit" test "$RC" -eq 0
  check "$mode laisse la configuration identique" cmp /tmp/conf.ref "$CONF"
done
run "$NONINT" --launchers-only --box-name autrebox
check "Une option explicite reste prioritaire" conf_is BOX_NAME autrebox
check "Les autres valeurs sont conservées" conf_is WAYLAND_ALIAS wayland-perso
run env BOX_NAME=envbox "$NONINT" --launchers-only
check "Une variable d'environnement prime sur la configuration" conf_is BOX_NAME envbox
cp /tmp/conf.ref "$CONF"
run "$S/setup-agent-ia-env.sh"
check "L'installation interactive aboutit sur une configuration existante" test "$RC" -eq 0
check "L'installation interactive propose les valeurs existantes" conf_is SHARED_DIR /srv/perso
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

echo "======================================="
if [[ $FAILED -eq 0 ]]; then
  echo "Tous les tests d'installation et de mise à jour ont réussi."
else
  echo "$FAILED vérification(s) en échec. Dernière sortie du script testé :" >&2
  tail -5 /tmp/out >&2
  exit 1
fi

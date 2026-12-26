#!/usr/bin/env bash
# Chemins, permissions, ai --bg, Git et désinstallation : exécution réelle dans un environnement
# isolé (voir lib-isolated.sh).
#
# Usage : tests/test_hardening.sh [racine-du-dépôt]
set -Eeuo pipefail

# shellcheck disable=SC1091
source "$(dirname -- "${BASH_SOURCE[0]}")/lib-isolated.sh" "$@"

NONINT="$S/setup-agent-ia-env-noninteractive.sh"
UNINST="$S/uninstall-agent-ia-env-noninteractive.sh"
SHARED=/srv/ia-projets
mode_is() { [[ "$(stat -c %a "$2")" == "$1" ]]; }
acl_has() { getfacl -cpE "$2" | grep -xF -- "$1"; }

echo "=== 1. Chemins dangereux ==="
# Uniquement des dossiers isolés : si la validation régressait, le script les modifierait vraiment.
# Les autres chemins sont testés sans exécution dans test_permissions_and_security.sh.
for dir in /etc /usr/local /home "/home/$MAIN" "/home/$MAIN/projets" /srv /var/lib; do
  before="$(stat -c '%a %G' "$dir" 2>/dev/null || true)"
  run "$NONINT" --agent-user "$BOT" --shared-dir "$dir"
  check "Installation refusée sur $dir" test "$RC" -ne 0
  check "$dir est intact" test "$(stat -c '%a %G' "$dir" 2>/dev/null || true)" = "$before"
done
reset_env
run "$NONINT" --agent-user "$BOT"
check "Installation acceptée sur $SHARED" test "$RC" -eq 0
mkdir -p /srv/autre && touch /srv/autre/fichier
run "$UNINST" --remove-shared-dir --shared-dir /srv/autre
check "Suppression refusée hors du dossier configuré" test "$RC" -ne 0
check "Le dossier non configuré est conservé" test -e /srv/autre/fichier

echo "=== 2. agent-fix-perms ==="
P="$SHARED/projet"
mkdir -p "$P/sous dossier"
echo texte > "$P/note.md"
echo '#!/bin/sh' > "$P/script.sh"
echo ancien > "$P/abime.md"
echo objet > "$P/objet"
chown -R "$BOT:$BOT" "$P"
setfacl -b "$P"/*
chmod 600 "$P/note.md"
chmod 700 "$P/script.sh" "$P/sous dossier"
chmod 444 "$P/objet"
# État laissé par les versions précédentes : x pour le groupe sur un simple document
chmod 640 "$P/abime.md"
setfacl -m g:iawork:rwx,m::rwx "$P/abime.md"
echo secret > /etc/victime
chmod 600 /etc/victime
ln -s /etc/victime "$P/lien"
mkfifo "$P/tube"
run agent-fix-perms
check "agent-fix-perms réussit" test "$RC" -eq 0
check "Document : lecture et écriture pour le groupe" acl_has "group:iawork:rw-" "$P/note.md"
check "Document : masque sans exécution" acl_has "mask::rw-" "$P/note.md"
check "Script : reste exécutable" acl_has "group:iawork:rwx" "$P/script.sh"
check "Ancien bit x retiré" acl_has "mask::rw-" "$P/abime.md"
check "Ancien bit x retiré du groupe nommé" acl_has "group:iawork:rw-" "$P/abime.md"
check "Fichier en lecture seule conservé" acl_has "group:iawork:r--" "$P/objet"
check "Dossier en 2770" mode_is 2770 "$P/sous dossier"
check "Dossier : ACL par défaut" acl_has "default:group:iawork:rwx" "$P/sous dossier"
check "Propriétaire conservé" test "$(stat -c %U "$P/note.md")" = "$BOT"
check "Racine du partage à root" test "$(stat -c '%U:%G %a' "$SHARED")" = "root:iawork 2770"
check "Cible d'un lien symbolique intacte" test "$(stat -c '%a %G' /etc/victime)" = "600 root"
check "L'utilisateur principal peut écrire" as_main bash -c "echo ok >> '$P/note.md'"
as_bot bash -c "umask 0002; echo neuf > '$P/neuf.md'"
check "Un nouveau fichier de l'agent est modifiable" as_main bash -c "echo ok >> '$P/neuf.md'"
run agent-fix-perms
run agent-fix-perms
check "Second passage : plus rien à corriger" grep -q ", 0 corrigés, 0 échecs" /tmp/out

mkdir "$P/fige" && touch "$P/fige/f" && chown -R "$BOT:$BOT" "$P/fige"
mount --bind "$P/fige" "$P/fige" && mount -o remount,ro,bind "$P/fige"
run agent-fix-perms
check "Un échec est signalé par le code retour" test "$RC" -ne 0
check "Pas de message de succès après un échec" bash -c '! grep -q "✓" /tmp/out'
umount "$P/fige"

# L'agent échange en boucle un dossier et un lien vers /etc pendant la correction
mkdir /etc/cible && chmod 755 /etc/cible
as_bot bash -c "cd '$P'; mkdir piege; ln -s /etc/cible appat
  while :; do mv -T piege x; mv -T appat piege; mv -T piege appat; mv -T x piege; done" >/dev/null 2>&1 &
RACER=$!
for (( i = 0; i < 40; i++ )); do run agent-fix-perms; done
kill "$RACER"
wait "$RACER" 2>/dev/null || true
check "Échange dossier/lien : la cible système est intacte" test "$(stat -c '%a %G' /etc/cible)" = "755 root"

echo "=== 3. ai --bg quand sudo demande un mot de passe ==="
cp /etc/sudoers /tmp/sudoers.ref
cp /etc/pam.d/sudo /tmp/pam.ref
echo "$MAIN:motdepasse" | chpasswd
sed -i "s/^$MAIN .*/$MAIN ALL=(ALL) ALL/" /etc/sudoers
printf 'auth required pam_unix.so\naccount sufficient pam_permit.so\nsession required pam_permit.so\n' > /etc/pam.d/sudo
chmod 1777 /srv
# Le terminal se ferme dès que ai rend la main ; la commande doit survivre
(sleep 1.5; echo motdepasse; sleep 1.5) \
  | as_main script -qec "ai --bg bash -c 'sleep 2; id -un > /srv/arriere-plan'" /dev/null >/tmp/out 2>&1 || true
check "La commande tourne encore après la fermeture du terminal" pgrep -u "$BOT" -x sleep
sleep 2.5
check "La commande détachée va jusqu'au bout, sous l'identité de l'agent" grep -qx "$BOT" /srv/arriere-plan
rm -rf /run/sudo/ts
RC=0
as_main setsid -w ai --bg touch /srv/jamais </dev/null >/tmp/out 2>&1 || RC=$?
check "Sans terminal ni ticket, l'échec est signalé" test "$RC" -ne 0
cp /tmp/sudoers.ref /etc/sudoers
cp /tmp/pam.ref /etc/pam.d/sudo

echo "=== 4. Portée du réglage Git ==="
as_main bash -c "umask 022; git init -q '$SHARED/depot'; git init -q ~/prive"
check "Dépôt partagé : écriture de groupe" test "$(as_main git -C "$SHARED/depot" config core.sharedRepository)" != ""
check "Dépôt personnel : réglage absent" test -z "$(as_main git -C "/home/$MAIN/prive" config core.sharedRepository || true)"
check "Dépôt personnel : droits inchangés" mode_is 755 "/home/$MAIN/prive/.git/objects"

echo "=== 5. Restauration du runtime après agent-stop ==="
run agent-stop
check "agent-stop réussit" test "$RC" -eq 0
rm -rf "/run/user/$(id -u "$BOT")"
run agent-run id -un
check "Un lanceur recrée le runtime" test -d "/run/user/$(id -u "$BOT")"
check "La commande s'exécute sous l'identité de l'agent" grep -qx "$BOT" /tmp/out
run ai --version
check "ai --version affiche la version" grep -qx "agent-ws $(cat /mnt/repo/lib/VERSION)" /tmp/out

echo "=== 6. Désinstallation ==="
printf '#!/bin/bash\nexit 8\n' > /usr/local/sbin/userdel
chmod 755 /usr/local/sbin/userdel
run "$UNINST" --all
check "Un échec de userdel est signalé" test "$RC" -ne 0
check "La configuration survit à l'échec" test -s "$CONF"
rm /usr/local/sbin/userdel
{ as_bot bash -c 'trap "" TERM; while :; do sleep 1; done'; } 2>/dev/null &
sleep 0.3
run "$UNINST" --all
check "--all aboutit malgré un processus récalcitrant" test "$RC" -eq 0
check "Le compte IA est supprimé" bash -c "! id $BOT"
check "Les projets sont conservés" test -e "$P/note.md"
check "Le groupe est conservé avec les projets" getent group iawork
check "Les projets restent accessibles" as_main cat "$P/note.md"
check "Lanceurs et fichiers annexes supprimés" bash -c '! ls /usr/local/bin/ai /usr/local/lib/agent-ws'
check "Configuration supprimée" test ! -e "$CONF"
check "Réglage Git retiré" bash -c "! grep -q includeIf /home/$MAIN/.gitconfig"
run "$NONINT" --agent-user "$BOT"
run "$UNINST" --all --remove-shared-dir
check "--all --remove-shared-dir aboutit" test "$RC" -eq 0
check "Les projets sont supprimés sur demande explicite" test ! -e "$SHARED"
check "Le groupe est supprimé" bash -c '! getent group iawork'

finish

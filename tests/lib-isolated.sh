#!/usr/bin/env bash
# Environnement isolé commun aux tests d'exécution réelle. À sourcer en tête de test avec "$@".
#
# Les scripts sont lancés avec de vrais comptes, sudo et permissions, dans un espace de noms
# privé (montages et PID) où /etc est une copie et où /home, /srv, /usr/local, etc. sont
# des tmpfs. Rien n'est écrit sur le système réel. pacman, systemctl, loginctl et distrobox
# sont simulés.

TESTS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SELF="$TESTS_DIR/$(basename -- "${BASH_SOURCE[1]}")"

if [[ "${1:-}" != "--inside" ]]; then
  REPO_SRC="${1:-$TESTS_DIR/..}"
  # Copie préalable : root dans un conteneur rootless ne lit pas forcément le dépôt partagé.
  STAGE="$(mktemp -d)"
  trap 'rm -rf "$STAGE"' EXIT
  mkdir "$STAGE/repo"
  cp -R "$REPO_SRC/scripts" "$REPO_SRC/lib" "$REPO_SRC/launchers" "$REPO_SRC/data" "$STAGE/repo/"
  cp "$TESTS_DIR/lib-isolated.sh" "$TESTS_DIR/fake-compositor.py" "$STAGE/"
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
cp -R "$STAGE/repo" /mnt/repo
cp "$STAGE/fake-compositor.py" /mnt/
cp -a /etc /mnt/etc
chmod -R a+rX /mnt/repo /mnt/fake-compositor.py
mount --bind /mnt/etc /etc
# Le paquet s'installe dans /usr : les écritures y restent en mémoire
mkdir /mnt/usr /mnt/usr-work
mount -t overlay -o lowerdir=/usr,upperdir=/mnt/usr,workdir=/mnt/usr-work overlay /usr
for dir in /home /srv /usr/local /run /var/log /var/lib /var/db /var/spool/mail /Projets /tmp; do
  if [[ -d "$dir" ]]; then mount -t tmpfs -o mode=755 tmpfs "$dir"; fi
done
mkdir -p /usr/local/{bin,sbin,lib} /run/user
# Comme dans un Distrobox, où /run/host donne accès aux fichiers de l'hôte
ln -s / /run/host
chmod 1777 /tmp
cd /

CONF=/etc/agent-ia-env.conf
# shellcheck disable=SC2034
S=/mnt/repo/scripts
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
# distrobox enter ... -- commande : exécute la commande sur place
cat > /usr/local/sbin/distrobox <<'EOF_MOCK'
#!/bin/bash
[[ "$1" == enter ]] || exit 0
while [[ $# -gt 0 && "$1" != "--" ]]; do shift; done
shift
[[ $# -gt 0 ]] && exec "$@"
EOF_MOCK
cat > /usr/local/sbin/loginctl <<'EOF_MOCK'
#!/bin/bash
if [[ "$1" == enable-linger ]]; then install -d -m 700 -o "$2" "/run/user/$(id -u "$2")"; fi
EOF_MOCK
chmod 755 /usr/local/sbin/*
useradd -m "$MAIN"

FAILED=0
check() {
  local desc="$1" output
  shift
  if output="$("$@" 2>&1)"; then
    echo "✓ $desc"
  else
    echo "❌ $desc" >&2
    # Distingue un vrai défaut d'un programme absent de la machine de test
    if [[ -n "$output" ]]; then printf '%s\n' "$output" | head -5 | sed 's/^/    /' >&2; fi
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
  # shellcheck disable=SC2034
  RC=0
  # shellcheck disable=SC2034
  as_main "$@" >/tmp/out 2>&1 </dev/null || RC=$?
}
# Appelée par les tests
# shellcheck disable=SC2329
reset_env() {
  userdel -r "$BOT" >/dev/null 2>&1 || true
  rm -rf "$CONF" /usr/local/{bin,share}/* /usr/local/lib/agent-ws /run/agent-ws \
    /etc/tmpfiles.d/agent-ws.conf /etc/sudoers.d/zz-agent-ws /etc/systemd/system/user-*.slice.d
}
finish() {
  echo "======================================="
  if [[ $FAILED -eq 0 ]]; then
    echo "Toutes les vérifications ont réussi."
  else
    echo "$FAILED vérification(s) en échec. Dernière sortie du script testé :" >&2
    tail -5 /tmp/out >&2
    exit 1
  fi
}

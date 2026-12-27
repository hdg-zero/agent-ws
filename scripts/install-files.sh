#!/usr/bin/env bash
# Copie les fichiers d'agent-ws depuis un clone. Utilisé par setup (préfixe /usr/local) et par le
# paquet Arch (préfixe /usr) : la liste des fichiers installés n'existe qu'ici.
#
# Usage : install-files.sh <racine de destination, ou ""> <préfixe>
set -Eeuo pipefail

if [[ $# -ne 2 || "$2" != /* ]]; then
  echo "Usage : install-files.sh <racine de destination, ou \"\"> <préfixe>" >&2
  exit 1
fi

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
target="$1$2"
# Lisibles par tous, quel que soit l'umask de l'appelant
umask 022

for file in "$repo"/launchers/*; do
  install -D -m 0755 -t "$target/bin" "$file"
done
for file in VERSION banner.txt common.sh start-portal.sh git-shared.conf \
  fix-shared-perms.py status.py wayland-sandbox.py; do
  install -D -m 0644 -t "$target/lib/agent-ws" "$repo/lib/$file"
done
for file in "$repo"/scripts/*.sh; do
  if [[ "${file##*/}" == install-files.sh ]]; then continue; fi
  install -D -m 0755 -t "$target/lib/agent-ws/scripts" "$file"
done
install -D -m 0644 -t "$target/share/applications" "$repo/data/agent-ws.desktop"
install -D -m 0644 -t "$target/share/icons/hicolor/scalable/apps" "$repo/data/agent-ws.svg"

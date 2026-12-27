#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Vérification de la syntaxe Bash ==="
SHELL_FILES=("$ROOT_DIR"/scripts/*.sh "$ROOT_DIR"/tests/*.sh "$ROOT_DIR"/launchers/* "$ROOT_DIR"/lib/common.sh "$ROOT_DIR"/packaging/build.sh)
for file in "${SHELL_FILES[@]}"; do bash -n "$file"; done
sh -n "$ROOT_DIR/lib/start-portal.sh"
bash -n "$ROOT_DIR/packaging/PKGBUILD"
sh -n "$ROOT_DIR/packaging/agent-ws.install"
echo "✓ Syntaxe Bash valide."

echo "=== Vérification de la syntaxe Python ==="
for file in "$ROOT_DIR"/lib/*.py "$ROOT_DIR"/tests/*.py; do
  python3 -I -c 'import sys; compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")' "$file"
done
echo "✓ Syntaxe Python valide."

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$ROOT_DIR/data/agent-ws.desktop"
  echo "✓ Entrée de menu valide."
fi

if command -v shellcheck >/dev/null 2>&1; then
  echo "=== Vérification ShellCheck ==="
  shellcheck -x -P SCRIPTDIR "${SHELL_FILES[@]}"
  # Ajouté aux profils de l'agent, donc sans directive ni shebang
  shellcheck -s sh "$ROOT_DIR/lib/start-portal.sh"
  echo "✓ ShellCheck passé avec succès (0 avertissement, 0 erreur)."
else
  echo "Avertissement : shellcheck n'est pas installé sur le système."
fi

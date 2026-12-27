#!/usr/bin/env bash
# Construit le paquet Arch du dernier commit dans un conteneur, puis l'y installe pour essai.
#
#   packaging/build.sh DOSSIER    écrit DOSSIER/agent-ws-any.pkg.tar.zst
#
# Le PKGBUILD récupère l'étiquette de la version ; ici, seule la source est remplacée par le
# dépôt local, pour vérifier un paquet avant de publier.
set -Eeuo pipefail

readonly package=agent-ws-any.pkg.tar.zst

inside() {
  local work=/home/constructeur/paquet commit version
  # Arch ne prend pas en charge les mises à jour partielles : tout est mis à jour.
  # Les dépendances du paquet ne sont installées qu'avec lui : un oubli y est ainsi détecté.
  pacman -Syu --noconfirm --needed base-devel git
  # makepkg refuse de tourner en root.
  useradd --create-home constructeur
  git config --system --add safe.directory '*'
  mkdir "$work"
  # Le commit est désigné : sur une étiquette, le dépôt n'a pas de branche courante.
  commit=$(git -C /depot rev-parse HEAD)
  sed "s|^source=.*|source=(\"agent-ws::git+file:///depot#commit=$commit\")|" /depot/packaging/PKGBUILD > "$work/PKGBUILD"
  cp /depot/packaging/agent-ws.install "$work/"
  chown -R constructeur "$work"
  SOURCE_DATE_EPOCH=$(git -C /depot log -1 --format=%ct)
  export SOURCE_DATE_EPOCH
  (cd "$work" && runuser -u constructeur -- env HOME=/home/constructeur makepkg --nodeps --noconfirm)

  pacman -U --noconfirm "$work"/agent-ws-*.pkg.tar.zst
  version=$(sed -n 's/^pkgver=//p' "$work/PKGBUILD")
  [[ "$(agent-ws --version)" == "agent-ws $version" ]]
  # Sans configuration, l'état reste lisible mais le code retour n'est pas nul
  agent-ws status --json | grep -F '"configured": false'
  runuser -u constructeur -- agent-ws setup --help >/dev/null
  [[ -f /usr/share/applications/agent-ws.desktop ]]
  install -m644 "$work"/agent-ws-*.pkg.tar.zst "/sortie/$package"
}

if [[ "${1:-}" == --inside ]]; then
  inside
  exit
fi

output=${1:?usage : packaging/build.sh DOSSIER}
mkdir -p "$output"
output=$(realpath "$output")
cd "$(dirname "$0")/.."
engine=$(command -v docker || command -v podman) || {
  echo "podman ou docker est requis." >&2
  exit 1
}
"$engine" run --rm --volume "$PWD:/depot:ro" --volume "$output:/sortie" \
  docker.io/library/archlinux:latest bash /depot/packaging/build.sh --inside

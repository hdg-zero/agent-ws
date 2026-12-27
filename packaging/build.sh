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
  local work=/home/constructeur/paquet repo=/home/constructeur/copie commit version status
  # Arch ne prend pas en charge les mises à jour partielles : tout est mis à jour.
  # Les dépendances du paquet ne sont installées qu'avec lui : un oubli y est ainsi détecté.
  pacman -Syu --noconfirm --needed base-devel git
  # makepkg refuse de tourner en root.
  useradd --create-home constructeur
  # Copie privée : le dépôt monté n'est pas forcément lisible par ce compte.
  cp -R /depot "$repo"
  mkdir "$work"
  # Le commit est désigné : sur une étiquette, le dépôt n'a pas de branche courante.
  commit=$(git -C "$repo" rev-parse HEAD)
  SOURCE_DATE_EPOCH=$(git -C "$repo" log -1 --format=%ct)
  sed "s|^source=.*|source=(\"agent-ws::git+file://$repo#commit=$commit\")|" /depot/packaging/PKGBUILD > "$work/PKGBUILD"
  cp /depot/packaging/agent-ws.install "$work/"
  chown -R constructeur "$work" "$repo"
  export SOURCE_DATE_EPOCH
  (cd "$work" && runuser -u constructeur -- env HOME=/home/constructeur makepkg --nodeps --noconfirm)

  pacman -U --noconfirm "$work"/agent-ws-*.pkg.tar.zst
  version=$(sed -n 's/^pkgver=//p' "$work/PKGBUILD")
  [[ "$(agent-ws --version)" == "agent-ws $version" ]]
  # Sans configuration, l'état reste lisible et le code retour vaut 2
  status=0
  agent-ws status --json > "$work/etat.json" || status=$?
  [[ "$status" -eq 2 ]]
  grep -F '"configured": false' "$work/etat.json"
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
# Le client docker peut être installé sans que son service tourne.
if docker info >/dev/null 2>&1; then
  engine=docker
elif command -v podman >/dev/null; then
  engine=podman
else
  echo "podman, ou docker avec son service démarré, est requis." >&2
  exit 1
fi
"$engine" run --rm --volume "$PWD:/depot:ro" --volume "$output:/sortie" \
  docker.io/library/archlinux:latest bash /depot/packaging/build.sh --inside

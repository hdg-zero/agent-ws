# Contribuer

## Organisation du dépôt

| Dossier | Contenu |
|---|---|
| `scripts/` | installation et désinstallation, interactives ou non, et leur bibliothèque commune |
| `launchers/` | commandes installées dans `/usr/bin` par le paquet, ou `/usr/local/bin` par les scripts |
| `lib/` | fichiers installés à côté, dans `lib/agent-ws` : fonctions des lanceurs, état et diagnostic, correction des permissions, socket Wayland restreint |
| `data/` | entrée de menu et icône |
| `packaging/` | paquet Arch |
| `docs/` | guides en français (référence) et en anglais (même structure) |
| `site/` | page publiée sur GitHub Pages |
| `tests/` | vérifications automatiques |

## Tests

```bash
tests/lint.sh                              # Bash, Python et ShellCheck
tests/test_permissions_and_security.sh     # validation des chemins et ACL
tests/test_install_update.sh               # installation et mise à jour
tests/test_hardening.sh                    # permissions, arrière-plan, désinstallation
tests/test_wayland.sh                      # affichage, avec un compositeur factice
tests/test_integration.sh                  # commande agent-ws, hôte, paquet Arch
packaging/build.sh DOSSIER                 # paquet du dernier commit, dans un conteneur
```

Les quatre derniers tests exécutent les vrais scripts avec de vrais comptes, dans un espace de noms isolé où `/etc`, `/home`, `/usr` et `/run` sont des copies ou des dossiers temporaires. Ils demandent `sudo` et ne modifient pas la machine. `pacman`, `systemctl`, `loginctl` et `distrobox` y sont simulés : la création réelle d'un conteneur reste à essayer à la main.

Chacun accepte la racine d'un autre dépôt en argument, pour vérifier qu'un test échoue bien sur l'ancien code.

## Règles

- Un correctif est accompagné d'un test qui échoue sans lui.
- Une modification d'un guide français est reportée dans le guide anglais.
- Les changements visibles sont décrits dans [CHANGELOG.md](CHANGELOG.md).
- Les messages de commit suivent [Conventional Commits](https://www.conventionalcommits.org/fr/).

## Publier une version

1. Mettre à jour `lib/VERSION`, `packaging/PKGBUILD` et `CHANGELOG.md`.
2. Fusionner dans `main`.
3. Créer l'étiquette `vX.Y.Z`. La publication GitHub est créée automatiquement avec les notes du journal, le paquet Arch, sa somme de contrôle et son attestation.

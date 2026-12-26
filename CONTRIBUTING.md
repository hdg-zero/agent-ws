# Contribuer

## Organisation du dépôt

| Dossier | Contenu |
|---|---|
| `scripts/` | installation et désinstallation, interactives ou non, et leur bibliothèque commune |
| `launchers/` | commandes installées dans `/usr/local/bin` |
| `lib/` | fichiers installés dans `/usr/local/lib/agent-ws` : fonctions des lanceurs, correction des permissions, socket Wayland restreint |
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
```

Les trois derniers exécutent les vrais scripts avec de vrais comptes, dans un espace de noms isolé où `/etc`, `/home`, `/usr/local` et `/run` sont des copies ou des dossiers temporaires. Ils demandent `sudo` et ne modifient pas la machine. `pacman`, `systemctl`, `loginctl` et `distrobox` y sont simulés : la création réelle d'un conteneur reste à essayer à la main.

Chacun accepte la racine d'un autre dépôt en argument, pour vérifier qu'un test échoue bien sur l'ancien code.

## Règles

- Un correctif est accompagné d'un test qui échoue sans lui.
- Une modification d'un guide français est reportée dans le guide anglais.
- Les changements visibles sont décrits dans [CHANGELOG.md](CHANGELOG.md).
- Les messages de commit suivent [Conventional Commits](https://www.conventionalcommits.org/fr/).

## Publier une version

1. Mettre à jour `lib/VERSION` et `CHANGELOG.md`.
2. Fusionner dans `main`.
3. Créer l'étiquette `vX.Y.Z`. La publication GitHub est créée automatiquement avec les notes du journal.

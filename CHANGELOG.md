# Journal des modifications

Le format est basé sur [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) et le projet suit le [versionnage sémantique](https://semver.org/lang/fr/).

## [Unreleased]

## [2.0.0] - 2026-12-27

Voir [Passer de la version 0.x à la version 2](docs/fr/mise-a-jour.md#passer-de-la-version-0x-à-la-version-2).

### Ajouté
- Socket Wayland restreint : les applications de l'agent ne peuvent plus capturer l'écran, simuler le clavier ni lire le presse-papiers en arrière-plan.
- `--wayland-mode direct`, pour les compositeurs sans `security-context-v1`.
- `ai --version`.
- Commande `agent-ws` : `terminal`, `status` (dont `--json`, sans `sudo`), `doctor`, `stop`, `fix-perms`, `setup` et `uninstall`.
- Paquet Arch, joint à chaque publication avec sa somme de contrôle et son attestation.
- Entrée de menu « Agent IA » et son icône. La fenêtre du terminal porte la classe `agent-ws`.
- Limites de ressources de l'agent, réglables avec `--cpu-weight` et `--memory-high`.
- `--passwordless`, facultatif : accès au compte de l'agent, et à lui seul, sans mot de passe.
- Tests d'installation, de mise à jour, de permissions, d'affichage et de désinstallation dans un environnement isolé.
- Guide de sécurité, guide de contribution, site du projet et intégration continue.

### Modifié
- Un redémarrage du compositeur ne demande plus de recréer le conteneur.
- L'agent n'a plus aucun droit sur le socket Wayland principal.
- Les lanceurs sont des fichiers du dépôt. Avec le paquet, ils sont dans `/usr`, sinon dans `/usr/local`.
- Le dossier du socket restreint est créé au démarrage : les lanceurs n'ont plus besoin de root, sauf après `agent-stop`.
- `agent-fix-perms` vérifie tout en un seul passage, ne corrige que ce qui doit l'être et indique le nombre d'éléments corrigés.
- `core.sharedRepository` ne concerne plus que le dossier partagé pour l'utilisateur principal.
- `uninstall --all` conserve les projets et leur groupe. `--remove-shared-dir` les supprime.
- L'installation non interactive ne pose plus de question à l'étape `pacman`.

### Corrigé
- L'installation interactive s'arrêtait sans message avant la création de l'utilisateur.
- `--update` et `--launchers-only` réinitialisaient la configuration.
- La mise à jour pouvait écraser les profils de l'agent.
- `ai --bg` ne lançait rien quand `sudo` demandait un mot de passe.
- `agent-fix-perms` rendait les documents exécutables.
- La désinstallation échouait si un processus de l'agent était encore actif.
- Les tâches lancées avec `ai --bg` s'arrêtaient avec le terminal.
- Le portail GTK démarre avec les commandes du conteneur, pour les sélecteurs de fichiers.

### Retiré
- Options `--wayland-alias` et `--skip-wayland-acl`, désormais ignorées avec un avertissement.

### Sécurité
- L'agent n'atteint plus le socket PipeWire de la session principale, qui lui donnait accès au son et au micro.
- La mise à jour n'écrit plus en root dans le home de l'agent, où un lien symbolique pouvait viser un fichier système.
- La correction des permissions ne suit plus aucun lien, même remplacé pendant son passage.
- Les dossiers système, les homes et les dossiers communs sont refusés comme dossier partagé, à l'installation et à la suppression.
- Le nom de l'image OCI est vérifié avant d'être écrit dans la configuration.

## [0.2.0] - 2026-09-06

### Ajouté
- `agent-fix-perms`, umask `0002` et premiers tests.

### Sécurité
- Refus des chemins contenant `..`.

## [0.1.0] - 2026-09-05

### Ajouté
- Première version étiquetée : installation, désinstallation, lanceurs et `agent-stop`.

[Unreleased]: https://github.com/hdg-zero/agent-ws/compare/v2.0.0...HEAD
[2.0.0]: https://github.com/hdg-zero/agent-ws/compare/v0.2.0...v2.0.0
[0.2.0]: https://github.com/hdg-zero/agent-ws/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/hdg-zero/agent-ws/releases/tag/v0.1.0

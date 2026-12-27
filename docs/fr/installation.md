# Installation

## Prérequis

Le script actuel cible principalement :

- Arch Linux ;
- une session Wayland, typiquement Hyprland. L'affichage isolé demande un compositeur qui propose `security-context-v1` (vérifié avec Hyprland 0.57, présent dans wlroots, donc Sway) ;
- `sudo` fonctionnel ;
- connectivité réseau ;
- les droits nécessaires pour installer des paquets et créer des comptes.

## Paquet Arch

Chaque version publiée contient un paquet et sa somme de contrôle :

```bash
curl -LO https://github.com/hdg-zero/agent-ws/releases/latest/download/agent-ws-any.pkg.tar.zst
curl -LO https://github.com/hdg-zero/agent-ws/releases/latest/download/SHA256SUMS
sha256sum --check SHA256SUMS
sudo pacman -U agent-ws-any.pkg.tar.zst
```

Pour vérifier aussi que le paquet a été construit par le dépôt : `gh attestation verify agent-ws-any.pkg.tar.zst --repo hdg-zero/agent-ws`.

Le paquet installe les commandes et leurs dépendances. Il ne crée ni compte ni conteneur, ce que fait ensuite l'assistant :

```bash
agent-ws setup
```

`agent-ws setup` sans option pose ses questions. Avec des options, il n'en pose aucune et accepte celles de l'[installation non interactive](#installation-non-interactive). Le reste de ce guide emploie les scripts d'un clone : `agent-ws setup` et `agent-ws uninstall` lancent les mêmes.

Si tu utilisais déjà un clone, voir [Passer d'un clone au paquet](mise-a-jour.md#passer-dun-clone-au-paquet).

## Comprendre avant d'installer

L'installation manuelle est la meilleure manière de comprendre :

- où se situe la vraie frontière de sécurité ;
- quels droits sont accordés ;
- quels chemins hôte sont exposés ;
- quelles hypothèses système le montage impose.

Les scripts fournis dans le dépôt sont des aides d'automatisation, pas le parcours de référence.

## Règle de sécurité préalable

N'exécute pas automatiquement des scripts shell trouvés dans des dépôts, y compris celui-ci, sans lecture préalable.

Avant d'exécuter un script :

1. lis son contenu ;
2. identifie les commandes `sudo`, `rm`, `useradd`, `usermod`, `setfacl`, `distrobox` et `podman` ;
3. vérifie les chemins modifiés ;
4. confirme que le comportement attendu correspond bien à ton poste.

## Installation manuelle

Le parcours manuel recommandé est :

1. créer un utilisateur Linux dédié ;
2. protéger le home principal avec des permissions strictes ;
3. créer un groupe et un dossier partagé ;
4. vérifier que l'utilisateur IA possède des entrées SubUID/SubGID valides ;
5. activer le linger pour obtenir `/run/user/<uid-agent>` ;
6. créer le Distrobox en tant qu'utilisateur IA, avec le dossier partagé monté ;
7. créer un socket Wayland restreint pour l'affichage ;
8. installer les outils dans le conteneur.

Tu peux ensuite utiliser les scripts seulement si tu veux reproduire ou automatiser ce comportement.

### Commandes manuelles

Après création de l'utilisateur, du groupe et du dossier partagé, vérifie les entrées SubUID/SubGID de l'utilisateur IA puis active son runtime :

```bash
grep '^agent:' /etc/subuid /etc/subgid
sudo loginctl enable-linger agent
```

Crée ensuite le Distrobox :

```bash
AGENT_UID="$(id -u agent)"

sudo -H -u agent \
  env \
  XDG_RUNTIME_DIR="/run/user/$AGENT_UID" \
  HOME=/home/agent \
  USER=agent \
  LOGNAME=agent \
  SHELL=/bin/bash \
  distrobox create --name agent-ia \
    --image docker.io/library/archlinux:latest \
    --volume /srv/ia-projets:/Projets:rw \
    --init-hooks "echo 'umask 0002' > /etc/profile.d/00-agent-umask.sh"
```

Depuis ta session graphique et la racine du dépôt, crée le socket Wayland restreint. À refaire après chaque redémarrage du compositeur, ce que les lanceurs font seuls :

```bash
sudo install -d -m 2750 -o "$USER" -g agent /run/agent-ws
python3 -I lib/wayland-sandbox.py "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "/run/agent-ws/$WAYLAND_DISPLAY"
sudo -u agent ln -sfn "/run/host/run/agent-ws/$WAYLAND_DISPLAY" "/run/user/$AGENT_UID/wayland-agent-ws-box"
```

Entre enfin dans le conteneur :

```bash
sudo -H -u agent \
  env \
  XDG_RUNTIME_DIR="/run/user/$AGENT_UID" \
  WAYLAND_DISPLAY=wayland-agent-ws-box \
  XDG_SESSION_TYPE=wayland \
  HOME=/home/agent \
  USER=agent \
  LOGNAME=agent \
  SHELL=/bin/bash \
  distrobox enter agent-ia
```

## Installation assistée par script

Le dépôt fournit deux variantes :

- `scripts/setup-agent-ia-env.sh` : version interactive, adaptée à une première installation ;
- `scripts/setup-agent-ia-env-noninteractive.sh` : version non interactive, adaptée à l'automatisation.

Version interactive :

```bash
chmod +x scripts/setup-agent-ia-env.sh
./scripts/setup-agent-ia-env.sh
```

Le script demande confirmation avant chaque étape structurante.

## Installation non interactive

La variante non interactive exécute les mêmes grandes étapes, sans questions intermédiaires.

Exemple minimal :

```bash
chmod +x scripts/setup-agent-ia-env-noninteractive.sh
./scripts/setup-agent-ia-env-noninteractive.sh
```

Exemple avec options :

```bash
./scripts/setup-agent-ia-env-noninteractive.sh \
  --agent-user agent \
  --shared-group iawork \
  --shared-dir /srv/ia-projets \
  --box-name agent-ia
```

Options utiles :

- `--preferred-terminal NAME` : spécifie le terminal préféré (par exemple `foot`, `alacritty`, `kitty`, etc.).
- `--wayland-mode restricted|direct` : `restricted` par défaut. `direct` donne accès au socket principal, sans filtrage (voir [Architecture](architecture.md#flux-graphique-wayland)).
- `--cpu-weight N` et `--memory-high VALEUR` : [limites de ressources](architecture.md#limites-de-ressources) de l'agent.
- `--passwordless` : accès au compte de l'agent sans mot de passe, voir [Sécurité](securite.md#accès-sans-mot-de-passe). `--no-passwordless` le retire.
- `--recreate-box`
- `--skip-host-packages`
- `--skip-launchers`
- `--skip-subids`
- `--skip-agent-runtime`
- `--skip-host-config`

### Serveur sans session graphique

Aucune session graphique n'est nécessaire à l'installation. Sans affichage, les lanceurs exécutent les commandes en mode texte. Si tu ouvres une session Wayland plus tard, rien n'est à recréer.

## Ce que fait le script

### 1. Installe les paquets hôte

Sous Arch, le script installe si nécessaire :

- `podman`
- `distrobox`
- `acl`
- `fuse-overlayfs`
- `slirp4netns`
- `passt`
- `python`, utilisé par les lanceurs

La version non interactive passe `--noconfirm` à `pacman`.

### 2. Crée ou réutilise l'utilisateur IA

Par défaut :

- utilisateur IA : `agent`
- shell : `/bin/bash`
- mot de passe verrouillé

Le compte est pensé pour un usage via `sudo -u`, pas comme session graphique complète.

### Image par défaut

L'image utilisée par défaut est :

```text
docker.io/library/archlinux:latest
```

### 3. Vérifie SubUID/SubGID

Le script vérifie que l'utilisateur IA possède une plage dans `/etc/subuid` et `/etc/subgid`.

Si une plage manque, il en ajoute une libre avec `usermod --add-subuids` et `usermod --add-subgids`. Sans ces mappings, Podman peut créer un conteneur qui ne mappe pas l'UID 0 et Distrobox échoue à la fin de la création.

### 4. Prépare le dossier partagé

Par défaut :

```text
/srv/ia-projets
```

Avec :

- groupe partagé `iawork` ;
- droits `2770` ;
- ACL par défaut en lecture/écriture/exécution pour le groupe partagé.

Le script refuse les dossiers système, les homes et les dossiers communs comme `/srv` ou `/opt`. Choisis un sous-dossier dédié.

### 5. Protège le home principal

Le script propose :

```bash
chmod 700 /home/<main-user>
```

C'est une étape clé. Sans cela, l'isolation du home principal est faible ou nulle.

### 6. Prépare le runtime de l'utilisateur IA

Le script active le linger :

```bash
sudo loginctl enable-linger agent
```

Puis il attend que le runtime réel existe :

```text
/run/user/<uid-agent>
```

Il ne crée plus ce dossier à la main.

### 7. Prépare l'hôte

Le script écrit deux fichiers :

- `/etc/tmpfiles.d/agent-ws.conf` crée le dossier du socket Wayland restreint à chaque démarrage ;
- `/etc/systemd/system/user-<uid-agent>.slice.d/50-agent-ws.conf` fixe les [limites de ressources](architecture.md#limites-de-ressources) de l'agent.

La version interactive propose aussi un accès au compte de l'agent [sans mot de passe](securite.md#accès-sans-mot-de-passe), refusé par défaut.

### 8. Crée le Distrobox

Le Distrobox est créé comme utilisateur IA, avec `/srv/ia-projets` monté dans `/Projets`. Il ne contient aucune référence à la session graphique : les lanceurs préparent l'affichage à chaque démarrage.

### 9. Installe les lanceurs

Le script écrit les fichiers suivants. Avec le paquet Arch, seul le premier est écrit : les autres sont déjà dans `/usr`.

- `/etc/agent-ia-env.conf`
- `/usr/local/bin/agent-ws`
- `/usr/local/bin/agent-ia-enter`
- `/usr/local/bin/agent-shell`
- `/usr/local/bin/agent-run`
- `/usr/local/bin/ai`
- `/usr/local/bin/agent-fix-perms`
- `/usr/local/bin/agent-stop`
- `/usr/local/lib/agent-ws/` : fonctions communes aux lanceurs, correction des permissions, état et diagnostic, socket Wayland restreint, réglage Git partagé et scripts d'installation
- `/usr/local/share/` : entrée de menu « Agent IA » et son icône

## Installation manuelle des outils dans le conteneur

L'installation d'outils de développement n'est plus automatisée par le script. C'est volontaire : cette étape n'est pas indispensable au montage de l'environnement, et elle ajoute de la fragilité inutile au processus d'installation.

Une fois dans le Distrobox, installe seulement ce dont tu as besoin.

Exemple sous Arch dans le conteneur :

```bash
sudo pacman -Syu --noconfirm
sudo pacman -S --needed --noconfirm git curl wget base-devel nodejs npm python python-pip
```

## Vérifications après installation

```bash
agent-ws doctor
```

La commande vérifie les comptes, les permissions, les limites et l'affichage, sans rien modifier. Elle donne la correction de chaque problème. Les vérifications suivantes permettent de contrôler les points essentiels soi-même.

### Vérifier que l'utilisateur IA ne lit pas le home principal

```bash
sudo -H -u agent ls /home/<main-user>
```

Résultat attendu :

```text
Permission denied
```

### Vérifier le dossier partagé

```bash
ls -ld /srv/ia-projets
getfacl /srv/ia-projets
```

### Entrer dans l'environnement IA

```bash
agent-ia-enter
```

Puis dans le conteneur :

```bash
cd /Projets
```

## Désinstallation

Avec le paquet Arch, `agent-ws uninstall` lance ces scripts. Retire ensuite le paquet avec `sudo pacman -Rs agent-ws`.

Deux variantes sont disponibles :

- `scripts/uninstall-agent-ia-env.sh` : version interactive ;
- `scripts/uninstall-agent-ia-env-noninteractive.sh` : version non interactive.

Le script de retrait est :

```bash
chmod +x scripts/uninstall-agent-ia-env.sh
./scripts/uninstall-agent-ia-env.sh
```

Il permet de supprimer au choix :

- le Distrobox ;
- les lanceurs ;
- l'accès à l'affichage Wayland ;
- le fichier de configuration, les limites de ressources et la règle `sudo` facultative ;
- le dossier partagé ;
- les sessions/processus de l'utilisateur IA ;
- le runtime `/run/user/<uid-agent>` ;
- les entrées `/etc/subuid` et `/etc/subgid` ;
- l'utilisateur IA ;
- le groupe partagé.

Exemple non interactif :

```bash
chmod +x scripts/uninstall-agent-ia-env-noninteractive.sh
./scripts/uninstall-agent-ia-env-noninteractive.sh \
  --remove-box \
  --remove-launchers \
  --remove-config
```

Pour tout supprimer dans le périmètre géré par le script :

```bash
./scripts/uninstall-agent-ia-env-noninteractive.sh --all
```

`--all` supprime aussi l'utilisateur IA, son home, son runtime et ses entrées SubUID/SubGID. **Les projets sont conservés**, ainsi que le groupe partagé qui permet d'y accéder.

Pour effacer aussi les projets et le groupe :

```bash
./scripts/uninstall-agent-ia-env-noninteractive.sh --all --remove-shared-dir
```

Cette option n'accepte que le dossier enregistré dans `/etc/agent-ia-env.conf`.

Sans option, la version non interactive échoue volontairement avec un message d'usage au lieu de ne rien faire silencieusement.

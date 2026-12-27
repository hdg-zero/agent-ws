# Utilisation quotidienne

## Commande `agent-ws`

```bash
agent-ws terminal            # terminal dédié dans le conteneur
agent-ws status              # état, conteneur et mémoire utilisée
agent-ws doctor              # vérifie l'installation, sans rien modifier
agent-ws stop                # arrête l'environnement
agent-ws fix-perms           # rétablit les droits du dossier partagé
agent-ws setup --update      # met à jour l'installation
```

L'entrée de menu « Agent IA » lance `agent-ws terminal`. Avec `kitty`, `foot` ou `alacritty`, la fenêtre porte la classe `agent-ws`, ce qui permet de lui associer une règle du compositeur.

### État pour un script ou un shell de bureau

`agent-ws status --json` lit l'état sans `sudo` et sans lancer Podman. Il se termine avec le code 0, ou 2 si agent-ws n'est pas configuré.

```json
{"version": "2.0.0", "configured": true, "state": "running", "agent_user": "agent", "agent_uid": 1001,
 "box": "agent-ia", "shared_dir": "/srv/ia-projets", "wayland_mode": "restricted",
 "memory_bytes": 1408409600, "memory_limit_bytes": 11811160064, "cpu_usec": 8915276476, "tasks": 315}
```

- `state` vaut `running` (conteneur actif), `idle` (conteneur arrêté, session de l'agent ouverte) ou `stopped`.
- `memory_bytes` exclut le cache de fichiers. `cpu_usec` est un cumul : l'utilisation se calcule entre deux lectures.
- Les quatre dernières valeurs sont `null` quand elles ne sont pas disponibles, ou sans limite pour `memory_limit_bytes`.
- Sans configuration, seuls `version`, `configured` et `state` sont présents.

## Commandes principales

### Entrer dans le Distrobox

```bash
agent-ia-enter
```

Ce lanceur :

- recharge la configuration depuis `/etc/agent-ia-env.conf` ;
- détecte automatiquement si Wayland est disponible (session graphique) ou bascule en mode CLI/headless ;
- prépare le socket Wayland restreint, s'il n'existe pas déjà ;
- applique l'umask `0002` pour garantir les droits d'écriture de groupe sur les nouveaux fichiers ;
- entre dans le Distrobox en tant qu'utilisateur IA.

### Ouvrir un terminal graphique comme utilisateur IA

```bash
agent-shell
```

Le script ouvre le terminal graphique préféré (configuré ou détecté automatiquement, par exemple `foot`, `alacritty`, `kitty`, etc.) sous l'identité du compte IA depuis la session graphique du compte principal.

### Exécuter une commande hôte comme utilisateur IA

```bash
agent-run <commande> [arguments...]
```

`agent-run` lance la commande sur l'hôte avec l'identité de `agent` (avec umask `0002`). En session Wayland, il transmet le socket restreint et force les backends Wayland (`ELECTRON_OZONE_PLATFORM_HINT`, `MOZ_ENABLE_WAYLAND`, `GDK_BACKEND`, `QT_QPA_PLATFORM`). En mode console ou sans tête, il s'exécute directement en mode CLI. Il utilise `/run/user/<uid-agent>` comme `XDG_RUNTIME_DIR` pour que les sockets IPC soient créés côté `agent`.

Exemple :

```bash
agent-run foot --working-directory=/home/agent
```

### Exécuter rapidement dans le conteneur Distrobox (`ai`)

Le raccourci `ai` pilote l'environnement Distrobox directement :

```bash
# Ouvrir un shell interactif dans le conteneur
ai

# Exécuter une commande dans le conteneur
ai <commande> [arguments...]

# Lancer une commande graphique ou longue en arrière-plan (complètement détachée du terminal)
ai --bg <commande> [arguments...]

# Restaurer les droits d'écriture partagés
ai --fix-perms

# Afficher la version installée
ai --version
```

> **Note :** L'option `--bg` détache complètement le processus du terminal hôte via une nouvelle session (`setsid`), libérant immédiatement le prompt et permettant de fermer la fenêtre de terminal sans interrompre l'application en arrière-plan. Si `sudo` demande un mot de passe, il est saisi avant le détachement. La sortie de la commande est consultable avec `journalctl -t agent-ws-bg`.

### Restaurer les droits d'écriture du dossier partagé

```bash
agent-fix-perms
```

Si des programmes ou des outils tiers créent des fichiers avec un masque restrictif, cette commande rétablit les droits du groupe sur `/srv/ia-projets` :

- les dossiers reçoivent le mode `2770` et les ACL par défaut ;
- les fichiers donnent au groupe les mêmes droits qu'à leur propriétaire : un document ne devient pas exécutable, et un fichier en lecture seule le reste ;
- les propriétaires sont conservés et les liens symboliques ne sont pas suivis.

La commande affiche le nombre d'éléments corrigés et se termine en erreur si certains n'ont pas pu l'être.

### Arrêter le conteneur et la session IA

```bash
agent-stop
```

Ce lanceur arrête proprement l'environnement IA en plusieurs étapes :

1. arrête le conteneur Distrobox (`distrobox stop -Y <box-name>`) ;
2. termine les processus résiduels de l'utilisateur IA (`pkill -u <agent-user>`) ;
3. clôture la session utilisateur systemd (`loginctl terminate-user <agent-user>`).

Options disponibles :

- `agent-stop --box-only` : arrête uniquement le conteneur Distrobox sans fermer la session utilisateur hôte ;
- `agent-stop --session-only` : ferme uniquement la session systemd et les processus résiduels sans appeler l'arrêt explicite de Distrobox ;
- `agent-stop --fix-perms` : répare les permissions d'écriture du dossier partagé avant arrêt ;
- `agent-stop --help` : affiche l'aide.

> **Note :** Après un arrêt via `agent-stop`, l'environnement peut être relancé immédiatement à tout moment via `ai`, `agent-ia-enter`, `agent-shell` ou `agent-run`. Les lanceurs réactivent et restaurent automatiquement la session systemd et le répertoire runtime `/run/user/<uid>`.

## Répertoire de travail recommandé

Dans le conteneur, travaille dans :

```bash
cd /Projets
```

Ce chemin correspond au dossier hôte partagé, typiquement :

```text
/srv/ia-projets
```

## Bonnes pratiques

### Travailler dans Git

Avant de laisser un agent modifier un projet, crée un point de reprise. Lance les commandes Git dans le conteneur :

```bash
ai git -C /Projets/<projet> status
ai git -C /Projets/<projet> add -A
ai git -C /Projets/<projet> commit -m "checkpoint avant session IA"
```

Après la session :

```bash
ai git -C /Projets/<projet> diff
```

L'agent peut écrire dans `.git/config` et `.git/hooks`. Une commande Git lancée sous ton compte principal dans ce dépôt exécuterait ce qu'il y a placé. Pour publier ou poursuivre le travail avec ton compte, passe par un clone, qui ne reprend ni la configuration ni les hooks :

```bash
git clone --no-local /srv/ia-projets/<projet> ~/src/<projet>
```

Voir [Sécurité](securite.md#projets-partagés).

### Limiter les secrets

Évite de stocker dans `/srv/ia-projets` :

- clés SSH ;
- tokens longue durée ;
- fichiers `.env` sensibles ;
- `kubeconfig` ;
- secrets cloud.

Privilégie des tokens dédiés, révocables et à périmètre réduit.

### Considérer `/home/agent` comme exposé à l'IA

Ce home n'est pas le tien, c'est celui de l'environnement IA. Garde-y uniquement :

- les outils ;
- les caches ;
- les identifiants nécessaires et limités ;
- les fichiers temporaires de travail.

### Recréer le Distrobox si nécessaire

Si l'environnement devient instable ou trop pollué :

1. sauvegarde les projets utiles dans `/srv/ia-projets` ;
2. supprime le Distrobox ;
3. relance le script d'installation ;
4. recrée le conteneur.

## Ce que l'architecture te permet de faire

- lancer des GUI Linux depuis le conteneur ;
- installer des SDK sans salir le poste principal ;
- garder un périmètre de fichiers explicite ;
- jeter et reconstruire l'environnement IA.

## Ce qu'elle ne garantit pas

- une isolation forte contre un logiciel malveillant ;
- une protection équivalente à un hyperviseur ;
- une sécurité parfaite si tu montes trop de répertoires hôte dans le conteneur.

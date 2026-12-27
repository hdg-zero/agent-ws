# Dépannage

Commence par `agent-ws doctor` : il vérifie l'installation et donne la commande qui corrige chaque problème.

## `chmod /run/user/1000/libpod: operation not permitted`

### Cause probable

Podman rootless a été lancé comme utilisateur IA mais avec le `XDG_RUNTIME_DIR` de l'utilisateur principal.

### Correction

Vérifie que l'utilisateur IA utilise bien :

```text
XDG_RUNTIME_DIR=/run/user/<uid-agent>
```

Le script `setup-agent-ia-env.sh` construit précisément les lanceurs autour de cette contrainte.

## `Failed to obtain podman configuration: lstat /run/user/1001: no such file or directory` (ou `Create it now, out of image...`)

### Cause probable

Après l'utilisation de `agent-stop`, la session de l'utilisateur IA a été clôturée via `loginctl terminate-user`, ce qui a démonté et supprimé le répertoire runtime `/run/user/<uid-agent>`. Lorsque `ai` ou `agent-ia-enter` est relancé, Podman rootless ne trouve plus son runtime et échoue, ce qui pousse Distrobox à croire par erreur que le conteneur n'existe plus.

### Correction immédiate

1. Réponds `n` (ou fais `Ctrl+C`) si Distrobox te demande s'il faut créer une image `fedora-toolbox`.
2. Relance le service utilisateur systemd pour restaurer le dossier runtime :
   ```bash
   sudo systemctl start user@1001.service
   ```
   *(Remplace `1001` par l'UID de ton utilisateur IA si différent).*
3. Relance `ai` ou `agent-ia-enter`.

### Correction pérenne

Mets à jour tes lanceurs vers la version qui restaure automatiquement le runtime :

```bash
./scripts/setup-agent-ia-env-noninteractive.sh --launchers-only
```

## `failed to connect to wayland; no compositor running?`

### Causes probables

- la commande n'a pas été lancée depuis la session graphique ;
- le compositeur a redémarré pendant que le conteneur tournait : les applications déjà ouvertes ont perdu leur affichage ;
- le compositeur ne propose pas `security-context-v1`.

### Correction

Relance `ai` ou `agent-ia-enter` depuis la session graphique active : le lanceur recrée le socket restreint. Il n'est pas nécessaire de recréer le conteneur.

Si le problème persiste, vérifie le socket de ta session, puis celui de l'agent :

```bash
ls -l "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
python3 -I /usr/lib/agent-ws/wayland-sandbox.py "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "/run/agent-ws/$WAYLAND_DISPLAY"; echo "code $?"
```

Sans le paquet Arch, remplace `/usr/lib` par `/usr/local/lib`.

- Code 0 : le socket restreint répond.
- Code 1 : le message affiché donne la cause.
- Code 3 : ton compositeur ne propose pas ce protocole. Voir la section suivante.

## `Attention : affichage graphique désactivé`

Le lanceur n'a pas pu créer le socket restreint, et n'utilise jamais le socket principal à sa place sans ton accord.

Si ton compositeur ne propose pas `security-context-v1`, tu peux accepter un accès sans filtrage. Les applications de l'agent pourront alors capturer l'écran et simuler le clavier :

```bash
./scripts/setup-agent-ia-env-noninteractive.sh --launchers-only --wayland-mode direct
```

## La capture d'écran ne fonctionne pas dans une application de l'agent

C'est voulu. Le socket restreint cache aux applications de l'agent la capture d'écran, le clavier virtuel et l'accès au presse-papiers en arrière-plan (voir [Architecture](architecture.md#flux-graphique-wayland)). Fais la capture depuis ta session, puis dépose le fichier dans `/srv/ia-projets`.

## `Authorization required, but no authorization protocol specified` puis `Error: cannot open display: :1`

### Cause probable

L'application essaie d'utiliser X11 via `DISPLAY=:1` au lieu de Wayland. C'est un cas fréquent avec des navigateurs basés sur Firefox comme `mullvad-browser`.

### Correction

Force Wayland au lancement :

```bash
MOZ_ENABLE_WAYLAND=1 mullvad-browser
```

Si nécessaire, vide aussi `DISPLAY` :

```bash
DISPLAY= MOZ_ENABLE_WAYLAND=1 mullvad-browser
```

Si cela corrige le problème, l'application partait bien sur le mauvais backend graphique.

Si un outil comme `antigravity` doit ouvrir le navigateur automatiquement, vérifie aussi que `xdg-open` pointe bien vers `mullvad-browser.desktop`. Après correction du navigateur par défaut ou du fichier desktop local, relance `antigravity` et, si besoin, le navigateur déjà ouvert.

## L'utilisateur IA lit encore `/home/<main-user>`

### Cause probable

Le home principal est trop permissif, ou des ACL le rendent encore accessible.

### Vérification

```bash
sudo -H -u agent ls /home/<main-user>
```

### Correction

```bash
chmod 700 /home/<main-user>
getfacl /home/<main-user>
```

Ensuite, retire les ACL non voulues si nécessaire.

## L'utilisateur principal ne peut pas modifier les fichiers créés par l'utilisateur IA

### Causes probables

1. **Masque POSIX ACL et umask restrictif :** Lorsqu'un programme (compilateur, outil IA, éditeur) crée un fichier avec un umask par défaut de `0022` (mode `0644`), le noyau Linux calcule le masque d'ACL (`mask::`) du fichier en le limitant aux bits de groupe (`r--`). Cela réduit les droits effectifs du groupe partagé à `#effective:r--`, interdisant l'écriture aux autres membres du groupe `iawork`.
2. Le groupe partagé, le `setgid` ou les ACL par défaut du dossier partagé ont sauté ou n'ont pas été appliqués récursivement.

### Vérification

```bash
ls -ld /srv/ia-projets
getfacl /srv/ia-projets
getfacl /srv/ia-projets/<fichier-pose-probleme>
```

Si `getfacl` affiche `group:iawork:rwx #effective:r--`, le masque d'ACL bride l'écriture.

### Correction automatique rapide

Lance la commande de réparation fournie :

```bash
agent-fix-perms
# ou via le raccourci ai :
ai --fix-perms
```

### Correction manuelle et pérenne

1. **Restaurer récursivement les droits et ACLs :**
   ```bash
   sudo chown root:iawork /srv/ia-projets
   sudo chgrp -R iawork /srv/ia-projets
   sudo find /srv/ia-projets -type d -exec chmod 2770 {} +
   sudo setfacl -R -m g:iawork:rwX /srv/ia-projets
   sudo setfacl -R -d -m g:iawork:rwx /srv/ia-projets
   ```

2. **Vérifier l'umask de l'utilisateur IA :**
   Dans `/home/agent/.bashrc` et `/home/agent/.profile`, vérifie que la directive suivante est présente :
   ```bash
   umask 0002
   ```

3. **Configurer Git pour le partage de groupe :**
   ```bash
   sudo -u agent git config --global core.sharedRepository group
   ```

## Le terminal `agent-shell` ne s'ouvre pas

### Causes probables

- aucun terminal pris en charge n'est installé sur l'hôte ;
- la commande n'a pas été lancée depuis une session Wayland ;
- le socket restreint n'a pas pu être créé (voir plus haut).

### Vérification

```bash
command -v foot
echo "$XDG_RUNTIME_DIR"
echo "$WAYLAND_DISPLAY"
```

### Correction

Installe un terminal pris en charge (`foot`, `alacritty`, `kitty`, `gnome-terminal`, `konsole` ou `xfce4-terminal`). Pour en préférer un, relance l'installation avec `--launchers-only --preferred-terminal NOM`.

## Le Distrobox existe déjà mais ne fonctionne plus correctement

### Correction

Supprime puis recrée le conteneur avec le script d'installation, surtout si :

- les volumes montés ne correspondent plus ;
- les dépendances du conteneur sont trop dégradées.

## Repartir de zéro

Si les essais ont laissé trop d'état intermédiaire, le plus fiable est de supprimer entièrement l'utilisateur IA puis de recréer l'environnement. `agent-ws uninstall --all` le fait en conservant les projets. S'il échoue, voici les commandes équivalentes :

```bash
sudo loginctl disable-linger agent 2>/dev/null || true
sudo loginctl terminate-user agent 2>/dev/null || true
sudo pkill -u agent 2>/dev/null || true
sudo rm -f /usr/local/bin/{ai,agent-ws,agent-ia-enter,agent-shell,agent-run,agent-fix-perms,agent-stop}
sudo rm -f /etc/agent-ia-env.conf /etc/tmpfiles.d/agent-ws.conf /etc/sudoers.d/zz-agent-ws
sudo rm -f /etc/systemd/system/user-1001.slice.d/50-agent-ws.conf
sudo rm -rf /usr/local/lib/agent-ws /run/agent-ws
sudo userdel -r agent
sudo rm -rf /home/agent /run/user/1001
sudo sed -i '/^agent:/d' /etc/subuid
sudo sed -i '/^agent:/d' /etc/subgid
sudo groupdel iawork 2>/dev/null || true
```

Supprime aussi `/srv/ia-projets` seulement si tu veux effacer les projets partagés :

```bash
sudo rm -rf /srv/ia-projets
```

## Perte du cache / jetons de session sur Antigravity (reconnexion obligatoire)

### Cause probable

L'application Antigravity utilise un processus d'arrière-plan écrit en Go (`language_server`) qui tente de stocker son jeton d'authentification directement via l'API DBus Secret Service de Linux (l'alias `/org/freedesktop/secrets/aliases/default`).

Dans un environnement isolé (comme cette architecture Distrobox sous l'utilisateur `agent`), l'utilisateur `agent` n'a pas de session graphique physique et son mot de passe est verrouillé. Par conséquent, aucun trousseau de clés (`login.keyring`) n'a été créé par défaut. Le serveur de langage échoue donc à déverrouiller et à utiliser la collection par défaut (erreur `failed to unlock correct collection` dans les logs `language_server.log`), ce qui empêche la persistance de la session.

### Correction

Il faut initialiser un trousseau de clés par défaut (`login.keyring`) persistant et non verrouillé (sans mot de passe) pour l'utilisateur `agent`.

1. **Installer gnome-keyring** dans le conteneur Distrobox :
   ```bash
   sudo pacman -S --needed gnome-keyring
   ```

2. **Créer manuellement le trousseau de clés par défaut** :
   Crée le fichier `/home/agent/.local/share/keyrings/login.keyring` avec le contenu suivant pour désactiver le verrouillage :
   ```ini
   [keyring]
   display-name=login
   ctime=0
   mtime=0
   lock-on-idle=false
   lock-after=false
   ```

3. **Ajuster les permissions** :
   ```bash
   chmod 700 /home/agent/.local/share/keyrings
   chmod 600 /home/agent/.local/share/keyrings/login.keyring
   ```

4. **Redémarrer le service de trousseau de clés** ou le conteneur. Lors du prochain appel de l'application, le jeton sera persisté dans le trousseau de clés virtuel déverrouillé automatiquement.

## Antigravity ne se lance pas (la commande se termine immédiatement sans ouvrir de fenêtre)

### Cause probable

L'application Antigravity (basée sur Electron) utilise un verrou d'instance unique (*single-instance lock*). Si un processus `antigravity` résiduel ou zombie tourne déjà en arrière-plan (par exemple suite à une déconnexion graphique ou à un plantage), toute nouvelle tentative de lancement détecte le verrou, demande à l'instance existante d'apparaître, puis s'arrête immédiatement (rendant le prompt). Si l'ancienne instance est bloquée ou fantôme, aucune fenêtre ne s'ouvre.

Un message d'erreur DBus peut s'afficher dans le terminal :
```text
Failed to connect to the bus: Failed to connect to socket /run/dbus/system_bus_socket: Aucun fichier ou dossier de ce nom
```
Cet avertissement est lié à l'isolement du conteneur, il est sans gravité et n'empêche pas le bon fonctionnement de l'application.

### Correction

Arrête tous les processus d'`antigravity` résiduels de l'utilisateur pour libérer le verrou :

```bash
killall -9 antigravity
```

Relance ensuite l'application normalement.

## Erreur d'ouverture de l'explorateur de dossiers/fichiers (Request ended / cannot open display)

### Cause probable

Dans les versions récentes d'Electron/Chromium, l'application tente d'utiliser l'API XDG Desktop Portal (`org.freedesktop.portal.FileChooser`) via D-Bus pour afficher les boîtes de dialogue de fichiers natives.

Comme le conteneur Distrobox utilise le bus D-Bus de l'utilisateur `agent`, la requête réveille le service `xdg-desktop-portal-gtk.service` de l'utilisateur. Cependant, ce service systemd démarre **sur l'hôte** (en dehors du conteneur) où le socket Wayland n'est pas accessible directement pour lui, provoquant l'erreur `cannot open display:` et annulant la requête (erreur `Request ended (non-user cancelled)`).

### Prise en charge automatique

Le lanceur `agent-ia-enter` (utilisé par `ai`) ainsi que la configuration par défaut du compte IA dans `setup-agent-ia-env.sh` gèrent ce cas automatiquement :
- Dès qu'une session Wayland est active, `agent-ia-enter` démarre `xdg-desktop-portal-gtk` en tâche de fond dans le conteneur avant d'exécuter la commande demandée.
- Les fichiers `~/.bashrc` et `~/.bash_profile` de l'utilisateur IA intègrent également cette vérification pour les sessions interactives.

### Relance manuelle si nécessaire

Si le portail a été arrêté ou doit être relancé manuellement :

```bash
# Depuis la session hôte (recommandé) :
ai --bg /usr/lib/xdg-desktop-portal-gtk -r

# Ou depuis l'intérieur du conteneur :
nohup /usr/lib/xdg-desktop-portal-gtk -r >/dev/null 2>&1 &
```

Tu peux vérifier que le service écoute sur le bus D-Bus avec :

```bash
dbus-send --session --dest=org.freedesktop.DBus --type=method_call --print-reply /org/freedesktop/DBus org.freedesktop.DBus.ListNames | grep "impl.portal.desktop.gtk"
```

## Quand arrêter de déboguer et passer à une VM

Si tu multiplies les exceptions, montages ou contournements pour faire fonctionner des outils non fiables, l'architecture sort de son cas d'usage. À ce stade, une VM dédiée est plus adaptée.

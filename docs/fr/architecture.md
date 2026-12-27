# Architecture

## Principe

L'utilisateur principal conserve sa session graphique et son home privé. Un second utilisateur Linux, dédié aux outils IA, lance Podman rootless et le conteneur Distrobox. Les projets sont échangés via un dossier partagé explicite.

Exemple de rôles :

- utilisateur principal : `archuser`
- utilisateur IA : `agent`
- groupe partagé : `iawork`
- dossier partagé : `/srv/ia-projets`
- Distrobox : `agent-ia`

## Pourquoi ne pas compter uniquement sur Distrobox

Distrobox est excellent pour :

- la reproductibilité ;
- le confort de développement ;
- l'intégration GUI ;
- l'isolement des dépendances.

En revanche, ce n'est pas une sandbox de sécurité forte. Son but est d'intégrer le conteneur à l'hôte, pas d'établir une séparation équivalente à une VM. La vraie frontière doit donc être le compte Linux dédié.

## Vue logique

```text
┌─────────────────────────────────────────────────────────────┐
│ Hôte Linux                                                  │
│                                                             │
│  Utilisateur principal                                      │
│  ├─ session Hyprland / Wayland                              │
│  ├─ /home/<main-user>                                       │
│  └─ socket Wayland /run/user/<uid-main>/wayland-X           │
│                                                             │
│  Utilisateur IA                                             │
│  ├─ /home/<agent-user>                                      │
│  ├─ Podman rootless via /run/user/<uid-agent>               │
│  └─ Distrobox                                               │
│                                                             │
│  Dossier partagé                                            │
│  └─ /srv/ia-projets                                         │
│                                                             │
└─────────────────────────────────────────────────────────────┘
```

## Flux fichiers

Le dossier partagé est l'espace volontairement exposé :

```text
main user  ── rwx ──┐
                    ▼
              /srv/ia-projets
                    ▲
agent user ── rwx ──┘
```

Le home principal ne doit pas être exposé :

```text
agent user ─X─> /home/<main-user>
```

La protection minimale recommandée est :

```bash
chmod 700 /home/<main-user>
```

## Flux graphique Wayland

Les applications graphiques s'exécutent dans le Distrobox, mais s'affichent dans la session Wayland de l'utilisateur principal. Elles passent par un socket restreint, distinct de celui de la session :

```text
Application GUI dans le Distrobox
        │ WAYLAND_DISPLAY=wayland-agent-ws-box
        ▼
/run/user/<uid-agent>/wayland-agent-ws-box      (lien symbolique)
        ▼
/run/agent-ws/wayland-X                          (socket restreint, vu sous /run/host dans le conteneur)
        ▼
Compositeur, qui sait que ce client est isolé
```

Le lanceur demande ce socket au compositeur avec le protocole [`security-context-v1`](https://wayland.app/protocols/security-context-v1), celui qu'utilise Flatpak. Le compositeur cache alors aux applications de l'agent les fonctions sensibles :

| Fonction | Socket principal | Socket restreint |
|---|---|---|
| Afficher des fenêtres, recevoir clavier et souris quand elles ont le focus | oui | oui |
| Copier et coller depuis une fenêtre active | oui | oui |
| Capturer l'écran ou une autre fenêtre | oui | non |
| Simuler le clavier ou la souris | oui | non |
| Lire le presse-papiers en arrière-plan | oui | non |
| Lister ou piloter les fenêtres, les écrans, le verrouillage | oui | non |

Ce tableau correspond à Hyprland 0.57, où 40 interfaces sur 73 restent visibles. Chaque compositeur décide de sa propre liste.

L'agent n'a aucun droit sur `/run/user/<uid-main>` ni sur le socket principal. Le socket restreint disparaît avec le compositeur et le lanceur suivant le recrée : redémarrer la session graphique ne demande pas de recréer le conteneur.

Si le compositeur ne propose pas ce protocole, les commandes s'exécutent sans affichage et un avertissement l'explique. Le mode `direct` donne alors accès au socket principal, sans filtrage. Il faut le demander avec `--wayland-mode direct`.

## Rôle des composants

### Utilisateur principal

Il garde :

- le home personnel ;
- la session graphique ;
- les secrets et fichiers sensibles ;
- l'administration via `sudo`.

### Utilisateur IA

Il porte :

- les caches et tokens IA ;
- les conteneurs Podman rootless ;
- le Distrobox ;
- les dépendances et outils de développement.

### Groupe partagé

Le groupe partagé permet aux deux utilisateurs d'écrire dans le même espace projet. Le script configure :

```bash
chown root:iawork /srv/ia-projets
chmod 2770 /srv/ia-projets
setfacl -m g:iawork:rwx,m::rwx /srv/ia-projets
setfacl -d -m g:iawork:rwx,m::rwx /srv/ia-projets
```

Le bit `setgid` garantit l'héritage du groupe sur les nouveaux fichiers, et l'application d'un `umask 0002` préserve le masque effectif d'écriture (`rw-`) pour le groupe partagé.

### Podman rootless

Podman doit être lancé avec le bon runtime utilisateur :

```text
XDG_RUNTIME_DIR=/run/user/<uid-agent>
```

Si Podman réutilise le runtime du compte principal, tu peux voir des erreurs du type :

```text
chmod /run/user/1000/libpod: operation not permitted
```

## Lancement sans root

L'installation prépare tout ce qui demande root : la session de l'agent (linger), le dossier `/run/agent-ws` (`tmpfiles.d`) et les limites de ressources. Au quotidien, les lanceurs utilisent `sudo` seulement pour devenir l'utilisateur IA. Il reste une exception : relancer la session de l'agent après `agent-ws stop`.

## Limites de ressources

L'agent et ses conteneurs sont regroupés par systemd dans `user-<uid-agent>.slice`. Deux réglages évitent qu'une compilation ou une fuite de mémoire bloque ta session :

| Réglage | Défaut | Effet |
|---|---|---|
| `--cpu-weight` | `50` | L'agent reçoit moitié moins de temps processeur que toi quand la machine est saturée, et tout ce qui est libre sinon. |
| `--memory-high` | `75%` | Au-delà, le noyau ralentit l'agent et récupère sa mémoire, sans tuer de processus. |

```bash
agent-ws setup --update --cpu-weight 100 --memory-high infinity   # aucune limite
```

## Hypothèses de sécurité réalistes

Cette architecture améliore fortement l'isolation pour un usage de développement assisté par IA, mais elle reste en dessous d'une VM.

Elle protège bien contre :

- la lecture accidentelle du home principal ;
- la pollution du poste principal par les dépendances ;
- l'exposition trop large des projets.

Elle protège mal contre :

- du code activement malveillant, notamment par le réseau et les projets partagés (voir [Sécurité](securite.md)) ;
- une compromission profonde de l'hôte ;
- un besoin d'isolation forte au niveau système.

## Quand choisir autre chose

Utilise une VM ou une machine séparée si :

- tu exécutes du code non fiable ;
- tu manipules des secrets très sensibles ;
- tu as besoin d'une isolation défensive forte plutôt que d'une isolation pratique.

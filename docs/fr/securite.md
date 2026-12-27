# Sécurité

Ce guide décrit ce que l'agent peut atteindre, ce qu'il ne peut pas atteindre, et les précautions qui restent à ta charge.

## Frontière

La séparation repose sur le compte Linux dédié et sur les permissions Unix. Distrobox n'ajoute pas de barrière : le conteneur partage le réseau et la liste des processus de l'hôte, et voit ses fichiers sous `/run/host` avec les droits de l'agent. Le `sudo` du conteneur ne donne pas de droits sur l'hôte, car Podman fonctionne sans root.

| Ressource | Accès de l'agent |
|---|---|
| `/home/<main-user>` | aucun, tant que le dossier reste en mode `0700` |
| `/srv/ia-projets` | lecture et écriture |
| Fichiers de l'hôte lisibles par tous, comme `/etc/passwd` | lecture |
| Affichage Wayland | fenêtres ordinaires, sans capture ni saisie simulée (mode `restricted`) |
| Son et micro de ta session | aucun (mode `restricted`) |
| Internet, réseau local et services en écoute sur `localhost` | complet |
| Liste des processus et leurs arguments | lecture |
| Lanceurs et configuration dans `/usr` et `/etc` | lecture, ils appartiennent à root |

## Projets partagés

C'est le chemin le plus direct entre l'agent et ton compte. Un fichier écrit par l'agent devient dangereux quand **toi** tu l'exécutes, parfois sans le savoir :

- `.git/config` et `.git/hooks` : même `git status` peut lancer une commande définie dans la configuration du dépôt ;
- `Makefile`, `package.json`, `build.rs`, `conftest.py` et tout script de projet ;
- `.vscode/`, `.idea/`, `.envrc` et les autres réglages chargés à l'ouverture d'un dossier.

Quatre habitudes réduisent ce risque :

1. Lance Git, les compilations et les tests dans le conteneur, avec `ai`.
2. Pour travailler ou publier depuis ton compte, [clone le dépôt](utilisation.md#travailler-dans-git) hors du dossier partagé avec `git clone --no-local`, et relis les modifications avant d'exécuter quoi que ce soit.
3. N'ajoute pas `safe.directory = *` à ta configuration Git. Cette valeur désactive le contrôle du propriétaire, qui bloque les commandes Git dans un dépôt créé par l'agent. Ce contrôle ne protège pas un dépôt que tu as créé toi-même : l'agent peut aussi en modifier la configuration.
4. N'exécute jamais avec `sudo` un script placé dans le dossier partagé. Cela vaut pour les scripts d'agent-ws : garde ton clone ailleurs.

## Affichage

En mode `restricted`, le compositeur cache aux applications de l'agent la capture d'écran, la saisie simulée et l'accès au presse-papiers en arrière-plan. Il reste deux points à connaître :

- une fenêtre de l'agent peut imiter une demande de mot de passe. Ne saisis le tien que dans une fenêtre que tu as ouverte ;
- une fenêtre de l'agent qui a le focus peut lire ce que tu viens de copier.

En mode `direct`, l'agent peut voir tout l'écran, taper à ta place et atteindre le son et le micro de ta session par son socket PipeWire. Réserve-le aux compositeurs sans `security-context-v1`.

X11 n'est pas transmis à l'agent. N'utilise pas `xhost +`, qui lui ouvrirait l'affichage X11 sans filtrage.

## Réseau

L'agent dispose du même réseau que toi. Protège par un mot de passe les services qui écoutent sur `localhost`, comme une base de données de développement. Agent-ws ne filtre pas les connexions sortantes : un agent peut envoyer ailleurs tout ce qu'il peut lire.

## Secrets

- Donne à l'agent des jetons dédiés, limités et révocables. Il peut lire tout ce que contient `/home/agent`.
- Ne dépose pas de secret dans le dossier partagé.
- Ne passe pas de secret en argument d'une commande : la liste des processus est visible.

## Accès sans mot de passe

Par défaut, `sudo` demande ton mot de passe pour passer au compte de l'agent. `agent-ws setup --update --passwordless` retire cette demande, pour le compte de l'agent seulement : root et les autres comptes restent protégés. La règle se trouve dans `/etc/sudoers.d/zz-agent-ws`, et `--no-passwordless` la supprime.

En contrepartie, tout programme lancé dans ta session peut lire les données de l'agent, dont ses jetons, et agir à sa place. La séparation dans l'autre sens, celle qui protège ton compte, ne change pas.

## Quand utiliser une VM

Le noyau est commun à l'hôte et au conteneur : une faille du noyau suffit à franchir la séparation. Pour exécuter du code que tu sais hostile ou manipuler des secrets très sensibles, utilise une machine virtuelle ou un poste séparé.

## Signaler une vulnérabilité

Voir [SECURITY.md](../../SECURITY.md).

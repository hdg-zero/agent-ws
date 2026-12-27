# Mise à jour

Avec le paquet Arch, installe la nouvelle version comme la [première fois](installation.md#paquet-arch), puis applique-la :

```bash
agent-ws setup --update
```

Depuis un clone :

```bash
git pull
./scripts/setup-agent-ia-env-noninteractive.sh --update
```

Tes données et le conteneur ne sont pas touchés. `ai --version` affiche la version installée, et le [journal des modifications](../../CHANGELOG.md) détaille chaque version.

> Lance ces commandes depuis un clone placé hors du dossier partagé. L'agent peut modifier tout ce qui se trouve dans `/srv/ia-projets`, donc aussi un script que tu exécuterais ensuite avec `sudo`.

## Ce que fait `--update`

1. **Conserve tes choix.** Les valeurs de `/etc/agent-ia-env.conf` sont reprises. Une option passée en ligne de commande reste prioritaire.
2. **Complète les profils de l'agent.** `umask 0002` est ajouté à `.bashrc`, `.profile` et `.bash_profile` s'il en est absent, sans modifier leur contenu et sans écrire en root dans ce home.
3. **Configure Git pour le groupe.** `core.sharedRepository` vaut `group` pour l'agent. Pour ton compte, le réglage est limité aux dépôts du dossier partagé (`includeIf`).
4. **Prépare l'hôte.** Le dossier du socket est créé au démarrage, et les [limites de ressources](architecture.md#limites-de-ressources) de l'agent sont appliquées.
5. **Installe les lanceurs** dans `/usr/local/bin` et leurs fichiers communs dans `/usr/local/lib/agent-ws`. Avec le paquet Arch, cette étape retire au contraire les copies de `/usr/local`.

Pour n'actualiser que les lanceurs, remplace `--update` par `--launchers-only`.

## Passer d'un clone au paquet

`/usr/local/bin` passe avant `/usr/bin` : les commandes installées depuis un clone masquent celles du paquet. Une fois le paquet installé, cette commande les retire et conserve ta configuration, tes projets et le conteneur :

```bash
/usr/lib/agent-ws/scripts/setup-agent-ia-env-noninteractive.sh --update
```

`agent-ws doctor` signale une double installation. Le clone ne sert plus et peut être supprimé.

## Passer de la version 0.x à la version 2

La mise à jour suffit. Le changement principal concerne l'affichage : les applications de l'agent passent par un [socket Wayland restreint](architecture.md#flux-graphique-wayland), qui ne permet plus de capturer l'écran ni de simuler le clavier. L'agent perd aussi l'accès à `/run/user/<uid-main>`, qui lui ouvrait le socket PipeWire de ta session, donc le son et le micro.

Vérifie ensuite ces points :

| Ce qui change | Que faire |
|---|---|
| Des shells ou applications de l'agent étaient ouverts pendant la mise à jour | Leurs fenêtres restent affichées, mais ils ne peuvent plus en ouvrir. Ferme-les avec `agent-stop`, puis relance `ai`. |
| Un outil de l'agent capture l'écran, simule le clavier ou lit le presse-papiers en arrière-plan | Il ne fonctionne plus, c'est l'effet recherché. `--wayland-mode direct` rétablit l'ancien accès, sans filtrage. |
| Le compositeur ne propose pas `security-context-v1` | Les commandes s'exécutent sans affichage, avec un avertissement. Utilise `--wayland-mode direct`. |
| L'agent n'avait aucune limite de ressources | Il cède désormais la priorité à ta session et ralentit au-delà de 75 % de la mémoire. Voir [Limites de ressources](architecture.md#limites-de-ressources). |
| Tes scripts emploient `--wayland-alias` ou `--skip-wayland-acl` | Ces options sont ignorées. Retire-les. |
| Tes scripts appellent `scripts/fix-shared-perms.py` ou les fonctions `step_*` | Utilise `agent-fix-perms` et les fonctions `setup_*`. |
| `core.sharedRepository` avait été activé pour tous tes dépôts | Retire-le avec `git config --global --unset core.sharedRepository`. |

### Conteneur créé avant la version 2

Il continue de fonctionner. Il garde cependant un montage du socket principal, que l'agent ne peut plus utiliser. Podman doit encore pouvoir l'atteindre au démarrage : les lanceurs donnent alors à l'agent le droit de traverser `/run/user/<uid-main>`, et le retirent dès que le conteneur a démarré.

Pour retirer ce montage en gardant les paquets installés, clone le conteneur. L'opération demande un espace disque équivalent à celui du conteneur :

```bash
agent-stop --box-only
agent-run distrobox create --yes --clone agent-ia --name agent-ia-v2 \
  --volume /srv/ia-projets:/Projets:rw \
  --init-hooks "echo 'umask 0002' > /etc/profile.d/00-agent-umask.sh"
./scripts/setup-agent-ia-env-noninteractive.sh --update --box-name agent-ia-v2
ai
```

Quand le nouveau conteneur te convient, supprime l'ancien :

```bash
agent-run distrobox rm agent-ia
```

Si tu préfères repartir d'un conteneur vide, utilise `--recreate-box`. Les paquets installés dans l'ancien sont alors perdus.

### Installations mises à jour avec une version 0.2

Dans la version 0.2, `--update` et `--launchers-only` réécrivaient la configuration avec les valeurs par défaut et pouvaient écraser les profils de l'agent. Vérifie `/etc/agent-ia-env.conf`, puis `.bashrc`, `.profile` et `.bash_profile` dans `/home/agent`. Les modèles d'origine sont dans `/etc/skel`.

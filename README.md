<div align="center">

<img src="assets/logo.svg" alt="Logo d'agent-ws" width="320" />

# agent-ws

**Donne à tes agents IA leur propre compte Linux, pas le tien.**

[Site](https://hdg-zero.github.io/agent-ws/) · [Documentation](docs/fr/README.md) · [English](#english) · [Journal des modifications](CHANGELOG.md)

</div>

---

Un agent IA lancé sous ton compte peut lire tes clés SSH, ton navigateur et tous tes projets. Agent-ws installe sur Arch Linux un compte séparé pour ces outils, avec un conteneur Distrobox et un seul dossier partagé. Les applications graphiques s'affichent dans ta session Wayland, sans pouvoir la filmer ni taper à ta place.

## Ce que l'agent peut atteindre

| Ressource | Accès |
|---|---|
| Ton home | aucun |
| `/srv/ia-projets` | lecture et écriture |
| Ton écran, ton clavier et ton micro | aucun, en dehors de ses propres fenêtres |
| Internet et réseau local | complet |

La frontière est le compte Linux, pas le conteneur. Elle convient au développement assisté par IA. Elle ne remplace pas une machine virtuelle pour exécuter du code hostile. Le [guide de sécurité](docs/fr/securite.md) détaille les limites et les précautions à prendre, notamment avec les dépôts Git partagés.

## Installer

Il faut Arch Linux et `sudo`. L'affichage demande une session Wayland dont le compositeur propose `security-context-v1`, comme Hyprland ou Sway.

Installe le paquet, puis lance l'assistant :

```bash
curl -LO https://github.com/hdg-zero/agent-ws/releases/latest/download/agent-ws-any.pkg.tar.zst
curl -LO https://github.com/hdg-zero/agent-ws/releases/latest/download/SHA256SUMS
sha256sum --check SHA256SUMS
sudo pacman -U agent-ws-any.pkg.tar.zst
agent-ws setup
```

L'assistant crée un compte et modifie des permissions. Il demande confirmation avant chaque étape. Pour lire les scripts avant de les lancer, ou te passer du paquet, pars d'un clone placé dans ton home, **hors** du futur dossier partagé :

```bash
git clone https://github.com/hdg-zero/agent-ws.git
cd agent-ws
./scripts/setup-agent-ia-env.sh
```

Il existe aussi une [version non interactive](docs/fr/installation.md#installation-non-interactive), et une [installation manuelle](docs/fr/installation.md#installation-manuelle) pour comprendre ou contrôler chaque commande.

Le conteneur est créé vide : installe-y seulement les outils dont tu as besoin.

## Utiliser

| Commande | Effet |
|---|---|
| `ai` | ouvre un shell dans le conteneur |
| `ai <commande>` | exécute une commande dans le conteneur |
| `ai --bg <commande>` | la détache du terminal, avec sa sortie dans le journal |
| `agent-shell` | ouvre un terminal de l'hôte sous le compte de l'agent |
| `agent-run <commande>` | exécute une commande de l'hôte sous le compte de l'agent |
| `agent-ws terminal` | ouvre un terminal dédié dans le conteneur, comme l'entrée de menu « Agent IA » |
| `agent-ws status` | affiche l'état et la mémoire utilisée, en JSON avec `--json` |
| `agent-ws doctor` | vérifie l'installation et donne la commande qui corrige chaque problème |
| `agent-ws fix-perms` | rétablit les droits du dossier partagé |
| `agent-ws stop` | arrête le conteneur et la session de l'agent |

Dans le conteneur, les projets se trouvent dans `/Projets`.

## Mettre à jour

Après l'installation du nouveau paquet :

```bash
agent-ws setup --update
```

Depuis un clone, lance `git pull` puis `./scripts/setup-agent-ia-env-noninteractive.sh --update`.

La configuration, les projets et le conteneur sont conservés. Si tu viens d'une version 0.x, lis [ce qui change avec la version 2](docs/fr/mise-a-jour.md#passer-de-la-version-0x-à-la-version-2).

## Documentation

- [Architecture](docs/fr/architecture.md)
- [Installation](docs/fr/installation.md)
- [Utilisation quotidienne](docs/fr/utilisation.md)
- [Mise à jour](docs/fr/mise-a-jour.md)
- [Sécurité](docs/fr/securite.md)
- [Dépannage](docs/fr/depannage.md)
- [Contribuer](CONTRIBUTING.md)

## English

An AI agent running under your account can read your SSH keys, your browser data, and all your projects. On Arch Linux, agent-ws sets up a separate account for these tools, with a Distrobox container and a single shared directory. Graphical applications appear in your Wayland session, without being able to record it or type for you.

The boundary is the Linux account, not the container. It suits AI-assisted development, and does not replace a virtual machine for running hostile code. Read the scripts before running them.

- [Architecture](docs/en/architecture.md)
- [Installation](docs/en/installation.md)
- [Daily usage](docs/en/usage.md)
- [Updating](docs/en/updating.md)
- [Security](docs/en/security.md)
- [Troubleshooting](docs/en/troubleshooting.md)

## Licence

[MIT](LICENSE)

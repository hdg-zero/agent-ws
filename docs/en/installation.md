# Installation

## Requirements

The current script mainly targets:

- Arch Linux;
- a Wayland session, typically Hyprland. The isolated display requires a compositor that offers `security-context-v1` (checked with Hyprland 0.57, available in wlroots and therefore Sway);
- working `sudo`;
- network connectivity;
- permissions to install packages and create users.

## Arch package

Each release contains a package and its checksum:

```bash
curl -LO https://github.com/hdg-zero/agent-ws/releases/latest/download/agent-ws-any.pkg.tar.zst
curl -LO https://github.com/hdg-zero/agent-ws/releases/latest/download/SHA256SUMS
sha256sum --check SHA256SUMS
sudo pacman -U agent-ws-any.pkg.tar.zst
```

To also verify that the repository built the package: `gh attestation verify agent-ws-any.pkg.tar.zst --repo hdg-zero/agent-ws`.

The package installs the commands and their dependencies. It creates neither the account nor the container, which the assistant then does:

```bash
agent-ws setup
```

Without options, `agent-ws setup` asks its questions. With options, it asks none and accepts those of the [non-interactive installation](#non-interactive-installation). The rest of this guide uses the scripts of a clone: `agent-ws setup` and `agent-ws uninstall` run the same ones.

If you were already using a clone, see [Switch from a clone to the package](updating.md#switch-from-a-clone-to-the-package).

## Understand before installing

The manual installation is the best way to understand:

- where the real security boundary is;
- which permissions are being granted;
- which host paths are exposed;
- which system assumptions the setup depends on.

The scripts in this repository are automation helpers, not the reference path.

## Security rule before anything else

Do not automatically run shell scripts found in repositories, including this one, without reading them first.

Before running a script:

1. read its contents;
2. identify `sudo`, `rm`, `useradd`, `usermod`, `setfacl`, `distrobox`, and `podman` commands;
3. verify the paths being modified;
4. confirm that the expected behavior matches your machine.

## Manual installation

The recommended manual flow is:

1. create a dedicated Linux user;
2. protect the main home directory with strict permissions;
3. create a shared group and shared directory;
4. verify valid SubUID/SubGID entries for the AI user;
5. enable linger to get `/run/user/<uid-agent>`;
6. create the Distrobox as the AI user, with the shared directory mounted;
7. create a restricted Wayland socket for the display;
8. install tools inside the container.

You can then use the scripts only if you want to reproduce or automate this behavior.

### Manual commands

After creating the user, group, and shared directory, check the AI user's SubUID/SubGID entries and enable its runtime:

```bash
grep '^agent:' /etc/subuid /etc/subgid
sudo loginctl enable-linger agent
```

Then create the Distrobox:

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

From your graphical session and the repository root, create the restricted Wayland socket. Repeat this after each compositor restart, which the launchers do on their own:

```bash
sudo install -d -m 2750 -o "$USER" -g agent /run/agent-ws
python3 -I lib/wayland-sandbox.py "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "/run/agent-ws/$WAYLAND_DISPLAY"
sudo -u agent ln -sfn "/run/host/run/agent-ws/$WAYLAND_DISPLAY" "/run/user/$AGENT_UID/wayland-agent-ws-box"
```

Finally, enter the container:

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

## Script-assisted installation

The repository provides two variants:

- `scripts/setup-agent-ia-env.sh`: interactive version, suitable for a first installation;
- `scripts/setup-agent-ia-env-noninteractive.sh`: non-interactive version, suitable for automation.

To run the interactive setup script:

```bash
chmod +x scripts/setup-agent-ia-env.sh
./scripts/setup-agent-ia-env.sh
```

The script asks for confirmation before each structural step.

## Non-interactive installation

The non-interactive variant executes the same main stages without intermediate prompts.

Minimal example:

```bash
chmod +x scripts/setup-agent-ia-env-noninteractive.sh
./scripts/setup-agent-ia-env-noninteractive.sh
```

Example with options:

```bash
./scripts/setup-agent-ia-env-noninteractive.sh \
  --agent-user agent \
  --shared-group iawork \
  --shared-dir /srv/ia-projets \
  --box-name agent-ia
```

Useful options:

- `--preferred-terminal NAME`: specifies the preferred terminal emulator (e.g. `foot`, `alacritty`, `kitty`, etc.).
- `--wayland-mode restricted|direct`: `restricted` by default. `direct` gives access to the main socket, without filtering (see [Architecture](architecture.md#wayland-gui-flow)).
- `--cpu-weight N` and `--memory-high VALUE`: the agent's [resource limits](architecture.md#resource-limits).
- `--passwordless`: access to the agent account without a password, see [Security](security.md#passwordless-access). `--no-passwordless` removes it.
- `--recreate-box`
- `--skip-host-packages`
- `--skip-launchers`
- `--skip-subids`
- `--skip-agent-runtime`
- `--skip-host-config`

### Server without a graphical session

The installation does not need a graphical session. Without a display, the launchers run commands in text mode. If you open a Wayland session later, nothing needs to be recreated.

## What the script does

### 1. Installs host packages

On Arch Linux, the script installs if necessary:

- `podman`
- `distrobox`
- `acl`
- `fuse-overlayfs`
- `slirp4netns`
- `passt`
- `python`, used by the launchers

The non-interactive version passes `--noconfirm` to `pacman`.

### 2. Creates or reuses the AI user

By default:

- AI user: `agent`
- shell: `/bin/bash`
- locked password

The account is designed to be used via `sudo -u`, not as a full graphical session.

### Default image

The validated v1 documentation defaults to:

```text
docker.io/library/archlinux:latest
```

### 3. Verifies SubUID/SubGID

The script checks that the AI user has a range in `/etc/subuid` and `/etc/subgid`.

If a range is missing, it adds an available range using `usermod --add-subuids` and `usermod --add-subgids`. Without these mappings, Podman might create a container that fails to map UID 0, causing Distrobox creation to fail at the end.

### 4. Prepares the shared directory

By default:

```text
/srv/ia-projets
```

With:

- shared group `iawork`;
- permissions `2770`;
- default read/write/execute ACLs for the shared group.

The script rejects system directories, home directories, and common directories such as `/srv` or `/opt`. Choose a dedicated subdirectory.

### 5. Protects the main home directory

The script proposes:

```bash
chmod 700 /home/<main-user>
```

This is a key step. Without it, main home isolation is weak or non-existent.

### 6. Prepares the AI user runtime

The script enables linger:

```bash
sudo loginctl enable-linger agent
```

Then it waits for the real runtime to exist:

```text
/run/user/<uid-agent>
```

It no longer creates this directory manually.

### 7. Prepares the host

The script writes two files:

- `/etc/tmpfiles.d/agent-ws.conf` creates the directory of the restricted Wayland socket at every boot;
- `/etc/systemd/system/user-<uid-agent>.slice.d/50-agent-ws.conf` sets the agent's [resource limits](architecture.md#resource-limits).

The interactive version also offers [passwordless access](security.md#passwordless-access) to the agent account, declined by default.

### 8. Creates the Distrobox

The Distrobox is created as the AI user, with `/srv/ia-projets` mounted to `/Projets`. It holds no reference to the graphical session: the launchers set up the display each time they start.

### 9. Installs launchers

The script writes the following files. With the Arch package, it only writes the first one: the others are already in `/usr`.

- `/etc/agent-ia-env.conf`
- `/usr/local/bin/agent-ws`
- `/usr/local/bin/agent-ia-enter`
- `/usr/local/bin/agent-shell`
- `/usr/local/bin/agent-run`
- `/usr/local/bin/ai`
- `/usr/local/bin/agent-fix-perms`
- `/usr/local/bin/agent-stop`
- `/usr/local/lib/agent-ws/`: shared launcher functions, permission repair, status and diagnostics, restricted Wayland socket, shared Git setting, and setup scripts
- `/usr/local/share/`: the "Agent IA" menu entry and its icon

## Manual installation of tools inside the container

Installing development tools is no longer automated by the setup script. This is intentional: this step is not strictly required for setting up the environment, and it adds unnecessary fragility to the setup process.

Once inside the Distrobox, install only what you need.

Example for Arch inside the container:

```bash
sudo pacman -Syu --noconfirm
sudo pacman -S --needed --noconfirm git curl wget base-devel nodejs npm python python-pip
```

## Post-installation checks

```bash
agent-ws doctor
```

This command checks the accounts, permissions, limits, and display without changing anything. It gives the fix for each problem. The checks below let you verify the essential points yourself.

### Check that the AI user cannot read the main home directory

```bash
sudo -H -u agent ls /home/<main-user>
```

Expected result:

```text
Permission denied
```

### Check the shared directory

```bash
ls -ld /srv/ia-projets
getfacl /srv/ia-projets
```

### Enter the AI environment

```bash
agent-ia-enter
```

Then inside the container:

```bash
cd /Projets
```

## Uninstall

With the Arch package, `agent-ws uninstall` runs these scripts. Then remove the package with `sudo pacman -Rs agent-ws`.

Two variants are available:

- `scripts/uninstall-agent-ia-env.sh`: interactive version;
- `scripts/uninstall-agent-ia-env-noninteractive.sh`: non-interactive version.

The uninstall script is:

```bash
chmod +x scripts/uninstall-agent-ia-env.sh
./scripts/uninstall-agent-ia-env.sh
```

It allows you to selectively remove:

- the Distrobox;
- the launchers;
- access to the Wayland display;
- the configuration file;
- the shared directory;
- AI user sessions/processes;
- the `/run/user/<uid-agent>` runtime;
- `/etc/subuid` and `/etc/subgid` entries;
- the AI user;
- the shared group.

Non-interactive example:

```bash
chmod +x scripts/uninstall-agent-ia-env-noninteractive.sh
./scripts/uninstall-agent-ia-env-noninteractive.sh \
  --remove-box \
  --remove-launchers \
  --remove-config
```

To remove everything within the scope managed by the script:

```bash
./scripts/uninstall-agent-ia-env-noninteractive.sh --all
```

`--all` also removes the AI user, its home directory, runtime, and SubUID/SubGID entries. **Projects are kept**, along with the shared group that gives access to them.

To delete the projects and the group as well:

```bash
./scripts/uninstall-agent-ia-env-noninteractive.sh --all --remove-shared-dir
```

This option only accepts the directory recorded in `/etc/agent-ia-env.conf`.

Without any options, the non-interactive variant fails intentionally with a usage message instead of silently doing nothing.

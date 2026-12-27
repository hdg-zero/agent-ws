# Updating

With the Arch package, install the new version as you did the [first time](installation.md#arch-package), then apply it:

```bash
agent-ws setup --update
```

From a clone:

```bash
git pull
./scripts/setup-agent-ia-env-noninteractive.sh --update
```

Your data and the container are left untouched. `ai --version` shows the installed version, and the [changelog](../../CHANGELOG.md) (in French) details each release.

> Run these commands from a clone located outside the shared directory. The agent can modify anything in `/srv/ia-projets`, including a script you would then run with `sudo`.

## What `--update` does

1. **Keeps your choices.** Values from `/etc/agent-ia-env.conf` are reused. An option passed on the command line still takes precedence.
2. **Completes the agent's profiles.** `umask 0002` is added to `.bashrc`, `.profile`, and `.bash_profile` when missing, without changing their content and without writing to that home as root.
3. **Configures Git for the group.** `core.sharedRepository` is set to `group` for the agent. For your account, the setting only applies to repositories inside the shared directory (`includeIf`).
4. **Prepares the host.** The socket directory is created at boot, and the agent's [resource limits](architecture.md#resource-limits) are applied.
5. **Installs the launchers** in `/usr/local/bin` and their shared files in `/usr/local/lib/agent-ws`. With the Arch package, this step removes the copies in `/usr/local` instead.

To refresh the launchers only, replace `--update` with `--launchers-only`.

## Switch from a clone to the package

`/usr/local/bin` comes before `/usr/bin`: commands installed from a clone hide those of the package. Once the package is installed, this command removes them and keeps your configuration, projects, and container:

```bash
/usr/lib/agent-ws/scripts/setup-agent-ia-env-noninteractive.sh --update
```

`agent-ws doctor` reports a double installation. The clone is no longer needed and can be deleted.

## Moving from version 0.x to version 2

The update is enough. The main change concerns the display: the agent's applications go through a [restricted Wayland socket](architecture.md#wayland-gui-flow), which no longer allows screen capture or simulated keyboard input. The agent also loses access to `/run/user/<uid-main>`, which opened your session's PipeWire socket to it, and therefore sound and the microphone.

Then check the following:

| What changes | What to do |
|---|---|
| Agent shells or applications were open during the update | Their windows stay visible, but they can no longer open new ones. Close them with `agent-stop`, then run `ai` again. |
| An agent tool captures the screen, simulates the keyboard, or reads the clipboard in the background | It no longer works, which is the intended effect. `--wayland-mode direct` restores the previous access, without filtering. |
| The compositor does not offer `security-context-v1` | Commands run without a display, with a warning. Use `--wayland-mode direct`. |
| The agent had no resource limits | It now yields to your session and slows down beyond 75% of the memory. See [Resource limits](architecture.md#resource-limits). |
| Your scripts use `--wayland-alias` or `--skip-wayland-acl` | These options are ignored. Remove them. |
| Your scripts call `scripts/fix-shared-perms.py` or the `step_*` functions | Use `agent-fix-perms` and the `setup_*` functions. |
| `core.sharedRepository` had been enabled for all your repositories | Remove it with `git config --global --unset core.sharedRepository`. |

### Container created before version 2

It keeps working. However, it still has a mount of the main socket, which the agent can no longer use. Podman must still be able to reach it at startup: the launchers then give the agent the right to traverse `/run/user/<uid-main>`, and remove it as soon as the container has started.

To remove this mount while keeping the installed packages, clone the container. This needs as much disk space as the container itself:

```bash
agent-stop --box-only
agent-run distrobox create --yes --clone agent-ia --name agent-ia-v2 \
  --volume /srv/ia-projets:/Projets:rw \
  --init-hooks "echo 'umask 0002' > /etc/profile.d/00-agent-umask.sh"
./scripts/setup-agent-ia-env-noninteractive.sh --update --box-name agent-ia-v2
ai
```

Once the new container suits you, remove the old one:

```bash
agent-run distrobox rm agent-ia
```

If you would rather start from an empty container, use `--recreate-box`. Packages installed in the old one are then lost.

### Installations updated with version 0.2

In version 0.2, `--update` and `--launchers-only` rewrote the configuration with default values and could overwrite the agent's profiles. Check `/etc/agent-ia-env.conf`, then `.bashrc`, `.profile`, and `.bash_profile` in `/home/agent`. The original templates are in `/etc/skel`.

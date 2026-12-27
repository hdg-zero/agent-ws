# Daily usage

## The `agent-ws` command

```bash
agent-ws terminal            # dedicated terminal in the container
agent-ws status              # state, container, and memory use
agent-ws doctor              # checks the installation without changing anything
agent-ws stop                # stops the environment
agent-ws fix-perms           # restores the shared directory's permissions
agent-ws setup --update      # updates the installation
```

The "Agent IA" menu entry runs `agent-ws terminal`. With `kitty`, `foot`, or `alacritty`, the window has the `agent-ws` class, so a compositor rule can target it. Command output is in French.

### State for a script or a desktop shell

`agent-ws status --json` reads the state without `sudo` and without running Podman. It exits with code 0, or 2 if agent-ws is not configured.

```json
{"version": "2.0.0", "configured": true, "state": "running", "agent_user": "agent", "agent_uid": 1001,
 "box": "agent-ia", "shared_dir": "/srv/ia-projets", "wayland_mode": "restricted",
 "memory_bytes": 1408409600, "memory_limit_bytes": 11811160064, "cpu_usec": 8915276476, "tasks": 315}
```

- `state` is `running` (container running), `idle` (container stopped, agent session open), or `stopped`.
- `memory_bytes` excludes the file cache. `cpu_usec` is a running total: usage is computed between two reads.
- The last four values are `null` when unavailable, or without a limit for `memory_limit_bytes`.
- Without a configuration, only `version`, `configured`, and `state` are present.

## Main commands

### Enter the Distrobox

```bash
agent-ia-enter
```

This launcher:

- reloads configuration from `/etc/agent-ia-env.conf`;
- automatically detects whether Wayland is available (graphical session) or switches to CLI/headless mode;
- sets up the restricted Wayland socket, unless it already exists;
- applies umask `0002` to preserve group write permissions on newly created files;
- enters the Distrobox as the AI user.

### Open a graphical terminal as the AI user

```bash
agent-shell
```

The script opens the preferred graphical terminal (configured or automatically detected, such as `foot`, `alacritty`, `kitty`, etc.) under the identity of the AI account directly from the main account's graphical session.

### Run a host command as the AI user

```bash
agent-run <command> [arguments...]
```

`agent-run` launches a command on the host under the identity of `agent` (with umask `0002`). In a Wayland session, it passes the restricted socket and forces Wayland backends (`ELECTRON_OZONE_PLATFORM_HINT`, `MOZ_ENABLE_WAYLAND`, `GDK_BACKEND`, `QT_QPA_PLATFORM`). In headless or terminal mode, it runs directly in CLI mode. It uses `/run/user/<uid-agent>` as `XDG_RUNTIME_DIR` so IPC sockets are created on the `agent` side.

Example:

```bash
agent-run foot --working-directory=/home/agent
```

### Quick execution inside the Distrobox container (`ai`)

The `ai` shortcut controls the Distrobox environment directly:

```bash
# Open an interactive shell inside the container
ai

# Run a command inside the container
ai <command> [arguments...]

# Run a graphical or long-running command in background (completely detached from terminal)
ai --bg <command> [arguments...]

# Restore shared group write permissions
ai --fix-perms

# Show the installed version
ai --version
```

> **Note:** The `--bg` option completely detaches the process from the host terminal via a new session (`setsid`), releasing the prompt immediately and allowing the terminal window to be closed without interrupting the background application. If `sudo` asks for a password, you enter it before the process detaches. The command output is available with `journalctl -t agent-ws-bg`.

### Restore shared folder write permissions

```bash
agent-fix-perms
```

If third-party programs or tools create files with restrictive permissions, this command restores the group's permissions on `/srv/ia-projets`:

- directories get mode `2770` and default ACLs;
- files give the group the same permissions as their owner: a document does not become executable, and a read-only file stays read-only;
- owners are preserved and symbolic links are not followed.

The command prints how many items it fixed and exits with an error if some could not be fixed.

### Stop the container and AI session

```bash
agent-stop
```

This launcher cleanly terminates the AI environment in multiple steps:

1. stops the Distrobox container (`distrobox stop -Y <box-name>`);
2. terminates remaining processes owned by the AI user (`pkill -u <agent-user>`);
3. closes the systemd user session (`loginctl terminate-user <agent-user>`).

Available options:

- `agent-stop --box-only`: only stops the Distrobox container without terminating the host user session;
- `agent-stop --session-only`: only terminates the systemd session and remaining processes without explicitly calling Distrobox stop;
- `agent-stop --fix-perms`: restores shared directory write permissions before shutting down;
- `agent-stop --help`: displays help.

> **Note:** After stopping via `agent-stop`, the environment can be restarted immediately at any time via `ai`, `agent-ia-enter`, `agent-shell`, or `agent-run`. Launchers automatically reactivate and restore the systemd user session and the runtime directory `/run/user/<uid>`.

## Recommended working directory

Inside the container, work in:

```bash
cd /Projets
```

This path maps to the host shared project directory, typically:

```text
/srv/ia-projets
```

## Best practices

### Work inside Git

Before letting an agent modify a project, create a checkpoint. Run Git commands inside the container:

```bash
ai git -C /Projets/<project> status
ai git -C /Projets/<project> add -A
ai git -C /Projets/<project> commit -m "checkpoint before AI session"
```

After the session:

```bash
ai git -C /Projets/<project> diff
```

The agent can write to `.git/config` and `.git/hooks`. A Git command run from your main account in this repository would execute whatever was placed there. To publish or continue the work from your account, use a clone, which copies neither the configuration nor the hooks:

```bash
git clone --no-local /srv/ia-projets/<project> ~/src/<project>
```

See [Security](security.md#shared-projects).

### Limit secrets

Avoid storing in `/srv/ia-projets`:

- SSH keys;
- long-lived tokens;
- sensitive `.env` files;
- `kubeconfig`;
- cloud credentials.

Prefer dedicated, revocable, scoped tokens.

### Treat `/home/agent` as exposed to the AI

This home directory is not your personal space; it belongs to the AI environment. Keep only:

- tools;
- caches;
- minimal required credentials;
- temporary working files.

### Recreate the Distrobox if necessary

If the environment becomes unstable or overly cluttered:

1. save useful projects into `/srv/ia-projets`;
2. remove the Distrobox container;
3. rerun the setup script;
4. recreate the container.

## What the architecture allows you to do

- run Linux GUIs from inside the container;
- install SDKs without cluttering the main host;
- keep an explicit, bounded file scope;
- throw away and rebuild the AI environment at will.

## What it does not guarantee

- strong isolation against active malware;
- protection equivalent to a hypervisor / VM;
- perfect security if you mount too many host directories into the container.

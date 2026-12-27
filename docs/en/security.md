# Security

This guide describes what the agent can reach, what it cannot reach, and the precautions that remain yours.

## Boundary

The separation relies on the dedicated Linux account and on Unix permissions. Distrobox adds no barrier: the container shares the host's network and process list, and sees its files under `/run/host` with the agent's rights. `sudo` inside the container gives no rights on the host, because Podman runs without root.

| Resource | Agent access |
|---|---|
| `/home/<main-user>` | none, as long as the directory stays in mode `0700` |
| `/srv/ia-projets` | read and write |
| World-readable host files, such as `/etc/passwd` | read |
| Wayland display | ordinary windows, without capture or simulated input (`restricted` mode) |
| Your session's sound and microphone | none (`restricted` mode) |
| Internet, local network, and services listening on `localhost` | full |
| Process list and arguments | read |
| Launchers and configuration in `/usr` and `/etc` | read, they belong to root |

## Shared projects

This is the most direct path between the agent and your account. A file written by the agent becomes dangerous when **you** execute it, sometimes without knowing:

- `.git/config` and `.git/hooks`: even `git status` can run a command defined in the repository's configuration;
- `Makefile`, `package.json`, `build.rs`, `conftest.py`, and any project script;
- `.vscode/`, `.idea/`, `.envrc`, and other settings loaded when a folder is opened.

Four habits reduce this risk:

1. Run Git, builds, and tests inside the container, with `ai`.
2. To work or publish from your account, [clone the repository](usage.md#work-inside-git) outside the shared directory with `git clone --no-local`, and review the changes before executing anything.
3. Do not add `safe.directory = *` to your Git configuration. This value disables the ownership check, which blocks Git commands in a repository created by the agent. That check does not protect a repository you created yourself: the agent can modify its configuration too.
4. Never run a script located in the shared directory with `sudo`. This applies to the agent-ws scripts: keep your clone elsewhere.

## Display

In `restricted` mode, the compositor hides screen capture, simulated input, and background clipboard access from the agent's applications. Two points remain:

- an agent window can imitate a password prompt. Only type yours in a window you opened;
- a focused agent window can read what you just copied.

In `direct` mode, the agent can see the whole screen, type for you, and reach your session's sound and microphone through its PipeWire socket. Keep it for compositors without `security-context-v1`.

X11 is not passed to the agent. Do not use `xhost +`, which would open the X11 display to it without filtering.

## Network

The agent has the same network as you. Protect services listening on `localhost`, such as a development database, with a password. Agent-ws does not filter outgoing connections: an agent can send anything it can read elsewhere.

## Secrets

- Give the agent dedicated, limited, and revocable tokens. It can read everything in `/home/agent`.
- Do not store secrets in the shared directory.
- Do not pass a secret as a command argument: the process list is visible.

## Passwordless access

By default, `sudo` asks for your password to switch to the agent account. `agent-ws setup --update --passwordless` removes this prompt, for the agent account only: root and the other accounts stay protected. The rule is in `/etc/sudoers.d/zz-agent-ws`, and `--no-passwordless` deletes it.

In return, any program running in your session can read the agent's data, including its tokens, and act in its place. The separation in the other direction, the one that protects your account, does not change.

## When to use a VM

The host and the container share the kernel: a kernel vulnerability is enough to cross the separation. To run code you know to be hostile or to handle highly sensitive secrets, use a virtual machine or a separate computer.

## Reporting a vulnerability

See [SECURITY.md](../../SECURITY.md).

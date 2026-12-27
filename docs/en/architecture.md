# Architecture

## Principle

The main user keeps their graphical session and private home directory. A second Linux user, dedicated to AI tools, runs rootless Podman and the Distrobox container. Projects are exchanged through an explicit shared directory.

Example roles:

- main user: `archuser`
- AI user: `agent`
- shared group: `iawork`
- shared directory: `/srv/ia-projets`
- Distrobox: `agent-ia`

## Why not rely on Distrobox alone

Distrobox is excellent for:

- reproducibility;
- developer ergonomics;
- GUI integration;
- dependency isolation.

However, it is not a strict security sandbox. Its purpose is host integration, not VM-grade separation. The actual boundary must therefore be the dedicated Linux account.

## Logical view

```text
┌─────────────────────────────────────────────────────────────┐
│ Linux host                                                   │
│                                                             │
│  Main user                                                  │
│  ├─ Hyprland / Wayland session                              │
│  ├─ /home/<main-user>                                       │
│  └─ Wayland socket /run/user/<uid-main>/wayland-X           │
│                                                             │
│  AI user                                                    │
│  ├─ /home/<agent-user>                                      │
│  ├─ rootless Podman via /run/user/<uid-agent>               │
│  └─ Distrobox                                               │
│                                                             │
│  Shared directory                                           │
│  └─ /srv/ia-projets                                         │
│                                                             │
└─────────────────────────────────────────────────────────────┘
```

## File flow

The shared directory is the intentionally exposed workspace:

```text
main user  ── rwx ──┐
                    ▼
              /srv/ia-projets
                    ▲
agent user ── rwx ──┘
```

The main home directory must not be exposed:

```text
agent user ─X─> /home/<main-user>
```

Recommended minimum protection:

```bash
chmod 700 /home/<main-user>
```

## Wayland GUI flow

GUI applications run inside Distrobox, but display in the main user's Wayland session. They go through a restricted socket, separate from the session's own:

```text
GUI app inside Distrobox
        │ WAYLAND_DISPLAY=wayland-agent-ws-box
        ▼
/run/user/<uid-agent>/wayland-agent-ws-box      (symbolic link)
        ▼
/run/agent-ws/wayland-X                          (restricted socket, seen under /run/host in the container)
        ▼
Compositor, which knows this client is sandboxed
```

The launcher requests this socket from the compositor with the [`security-context-v1`](https://wayland.app/protocols/security-context-v1) protocol, the one Flatpak uses. The compositor then hides sensitive features from the agent's applications:

| Feature | Main socket | Restricted socket |
|---|---|---|
| Show windows, receive keyboard and mouse input while focused | yes | yes |
| Copy and paste from an active window | yes | yes |
| Capture the screen or another window | yes | no |
| Simulate keyboard or mouse input | yes | no |
| Read the clipboard in the background | yes | no |
| List or control windows, outputs, or the lock screen | yes | no |

This table reflects Hyprland 0.57, where 40 of 73 interfaces stay visible. Each compositor decides its own list.

The agent has no rights on `/run/user/<uid-main>` or on the main socket. The restricted socket disappears with the compositor and the next launcher recreates it: restarting the graphical session does not require recreating the container.

If the compositor does not offer this protocol, commands run without a display and a warning explains why. The `direct` mode then gives access to the main socket, without filtering. You must request it with `--wayland-mode direct`.

## Component roles

### Main user

Keeps:

- personal home directory;
- graphical session;
- sensitive files and secrets;
- administrative control through `sudo`.

### AI user

Owns:

- AI caches and tokens;
- rootless Podman containers;
- the Distrobox environment;
- development tools and dependencies.

### Shared group

The shared group allows both users to write to the same project space. The script configures:

```bash
chown root:iawork /srv/ia-projets
chmod 2770 /srv/ia-projets
setfacl -m g:iawork:rwx,m::rwx /srv/ia-projets
setfacl -d -m g:iawork:rwx,m::rwx /srv/ia-projets
```

The `setgid` bit guarantees group inheritance on new files, and applying `umask 0002` preserves the effective write mask (`rw-`) for the shared group.

### Rootless Podman

Podman must be launched with the correct user runtime:

```text
XDG_RUNTIME_DIR=/run/user/<uid-agent>
```

If Podman reuses the main account's runtime, you may see errors such as:

```text
chmod /run/user/1000/libpod: operation not permitted
```

## Running without root

The installation prepares everything that needs root: the agent's session (linger), the `/run/agent-ws` directory (`tmpfiles.d`), and the resource limits. In daily use, the launchers only use `sudo` to become the AI user. One exception remains: restarting the agent's session after `agent-ws stop`.

## Resource limits

systemd groups the agent and its containers in `user-<uid-agent>.slice`. Two settings prevent a build or a memory leak from freezing your session:

| Setting | Default | Effect |
|---|---|---|
| `--cpu-weight` | `50` | The agent gets half as much processor time as you when the machine is saturated, and everything that is idle otherwise. |
| `--memory-high` | `75%` | Beyond this, the kernel slows the agent down and reclaims its memory, without killing processes. |

```bash
agent-ws setup --update --cpu-weight 100 --memory-high infinity   # no limits
```

## Realistic security assumptions

This architecture significantly improves isolation for AI-assisted development, but it remains below a VM.

It protects well against:

- accidental reading of the main home directory;
- polluting the main workstation with dependencies;
- uncontrolled project sprawl.

It does not protect well against:

- actively malicious code, notably through the network and shared projects (see [Security](security.md));
- deep host compromise;
- workloads requiring strong system-level isolation.

## When to choose something else

Use a VM or a separate machine if:

- you run untrusted code;
- you manipulate highly sensitive secrets;
- you need strong defensive isolation rather than practical workstation hygiene.

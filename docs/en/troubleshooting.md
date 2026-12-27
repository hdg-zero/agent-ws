# Troubleshooting

Start with `agent-ws doctor`: it checks the installation and gives the command that fixes each problem.

## `chmod /run/user/1000/libpod: operation not permitted`

### Likely cause

Rootless Podman was started as the AI user but with the main user's `XDG_RUNTIME_DIR`.

### Fix

Make sure the AI user runs with:

```text
XDG_RUNTIME_DIR=/run/user/<uid-agent>
```

The `setup-agent-ia-env.sh` script builds the launchers specifically around this constraint.

## `Failed to obtain podman configuration: lstat /run/user/1001: no such file or directory` (or `Create it now, out of image...`)

### Likely cause

After running `agent-stop`, the AI user session was closed via `loginctl terminate-user`, which unmounted and deleted the runtime directory `/run/user/<uid-agent>`. When `ai` or `agent-ia-enter` is subsequently run, rootless Podman cannot find its runtime directory and fails, which tricks Distrobox into assuming the container does not exist.

### Immediate fix

1. Answer `n` (or press `Ctrl+C`) if Distrobox asks whether to create a `fedora-toolbox` image.
2. Restart the systemd user service to restore the runtime directory:
   ```bash
   sudo systemctl start user@1001.service
   ```
   *(Replace `1001` with your AI user's UID if different).*
3. Run `ai` or `agent-ia-enter` again.

### Permanent fix

Update your launchers to the version that automatically restores the runtime directory:

```bash
./scripts/setup-agent-ia-env-noninteractive.sh --launchers-only
```

## `failed to connect to wayland; no compositor running?`

### Likely causes

- the command was not started from the graphical session;
- the compositor restarted while the container was running: applications that were already open lost their display;
- the compositor does not offer `security-context-v1`.

### Fix

Run `ai` or `agent-ia-enter` again from the active graphical session: the launcher recreates the restricted socket. The container does not need to be recreated.

If the problem persists, check your session's socket, then the agent's:

```bash
ls -l "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY"
python3 -I /usr/lib/agent-ws/wayland-sandbox.py "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "/run/agent-ws/$WAYLAND_DISPLAY"; echo "code $?"
```

Without the Arch package, replace `/usr/lib` with `/usr/local/lib`.

- Code 0: the restricted socket responds.
- Code 1: the displayed message gives the cause.
- Code 3: your compositor does not offer this protocol. See the next section.

## `Attention : affichage graphique désactivé` (display disabled)

The launcher could not create the restricted socket, and never uses the main socket instead without your consent.

If your compositor does not offer `security-context-v1`, you can accept unfiltered access. The agent's applications will then be able to capture the screen and simulate the keyboard:

```bash
./scripts/setup-agent-ia-env-noninteractive.sh --launchers-only --wayland-mode direct
```

## Screen capture does not work in an agent application

This is intended. The restricted socket hides screen capture, virtual keyboards, and background clipboard access from the agent's applications (see [Architecture](architecture.md#wayland-gui-flow)). Take the capture from your session, then drop the file in `/srv/ia-projets`.

## `Authorization required, but no authorization protocol specified` then `Error: cannot open display: :1`

### Likely cause

The application is trying to use X11 through `DISPLAY=:1` instead of Wayland. This is a common case with Firefox-based browsers such as `mullvad-browser`.

### Fix

Force Wayland when launching it:

```bash
MOZ_ENABLE_WAYLAND=1 mullvad-browser
```

If needed, clear `DISPLAY` as well:

```bash
DISPLAY= MOZ_ENABLE_WAYLAND=1 mullvad-browser
```

If this fixes it, the application was selecting the wrong graphical backend.

If a tool such as `antigravity` needs to open the browser automatically, also verify that `xdg-open` resolves to `mullvad-browser.desktop`. After fixing the default browser or the local desktop entry, restart `antigravity` and, if needed, the browser process that was already running.

## The AI user can still read `/home/<main-user>`

### Likely cause

The main home directory permissions or ACLs are too permissive.

### Check

```bash
sudo -H -u agent ls /home/<main-user>
```

### Fix

```bash
chmod 700 /home/<main-user>
getfacl /home/<main-user>
```

Then remove any unexpected ACLs if needed.

## The main user cannot edit files created by the AI user

### Likely causes

1. **POSIX ACL mask and restrictive umask:** When an application (compiler, AI tool, editor) creates a file with a default umask of `0022` (mode `0644`), the Linux kernel sets the file's ACL mask (`mask::`) to the group permission bits (`r--`). This restricts the effective group permissions to `#effective:r--`, preventing other members of the `iawork` group from writing to the file.
2. The shared group, `setgid`, or default ACLs on the shared directory were removed or not applied recursively.

### Check

```bash
ls -ld /srv/ia-projets
getfacl /srv/ia-projets
getfacl /srv/ia-projets/<problematic-file>
```

If `getfacl` displays `group:iawork:rwx #effective:r--`, the ACL mask is restricting write access.

### Quick automated fix

Run the provided repair command:

```bash
agent-fix-perms
# or via the ai shortcut:
ai --fix-perms
```

### Manual permanent fix

1. **Recursively restore permissions and ACLs:**
   ```bash
   sudo chown root:iawork /srv/ia-projets
   sudo chgrp -R iawork /srv/ia-projets
   sudo find /srv/ia-projets -type d -exec chmod 2770 {} +
   sudo setfacl -R -m g:iawork:rwX /srv/ia-projets
   sudo setfacl -R -d -m g:iawork:rwx /srv/ia-projets
   ```

2. **Verify the AI user's umask:**
   In `/home/agent/.bashrc` and `/home/agent/.profile`, make sure the following line is present:
   ```bash
   umask 0002
   ```

3. **Configure Git for group sharing:**
   ```bash
   sudo -u agent git config --global core.sharedRepository group
   ```

## `agent-shell` does not open

### Likely causes

- no supported terminal is installed on the host;
- the command was not started from a Wayland session;
- the restricted socket could not be created (see above).

### Check

```bash
command -v foot
echo "$XDG_RUNTIME_DIR"
echo "$WAYLAND_DISPLAY"
```

### Fix

Install a supported terminal (`foot`, `alacritty`, `kitty`, `gnome-terminal`, `konsole`, or `xfce4-terminal`). To prefer one, run the setup again with `--launchers-only --preferred-terminal NAME`.

## The Distrobox already exists but no longer works properly

### Fix

Remove and recreate the container with the setup script, especially if:

- the mounted volumes no longer match;
- container dependencies are corrupted.

## Start over from scratch

If trials have left too much intermediate state, the most reliable way is to delete the AI user completely and recreate the environment. `agent-ws uninstall --all` does this and keeps your projects. If it fails, here are the equivalent commands:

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

Only remove `/srv/ia-projets` if you want to wipe the shared projects:

```bash
sudo rm -rf /srv/ia-projets
```

## Loss of session cache / tokens on Antigravity (forced to log in on every launch)

### Likely cause

The Antigravity application uses a Go-based backend (`language_server`) that attempts to store its authentication tokens directly via the Linux DBus Secret Service API (specifically resolving the `/org/freedesktop/secrets/aliases/default` alias).

In our isolated environment running under the dedicated system user `agent`, there is no active graphical desktop session and the user's password is locked. As a result, no default keyring (`login.keyring`) was initialized. The language server fails to unlock the collection (error `failed to unlock correct collection` in `language_server.log`), preventing the session from being persisted.

### Fix

You need to manually initialize a persistent and unlocked (blank password) `login.keyring` for the `agent` user.

1. **Install gnome-keyring** inside the Distrobox container:
   ```bash
   sudo pacman -S --needed gnome-keyring
   ```

2. **Manually create the default keyring**:
   Create the file `/home/agent/.local/share/keyrings/login.keyring` with the following contents to disable automatic locking:
   ```ini
   [keyring]
   display-name=login
   ctime=0
   mtime=0
   lock-on-idle=false
   lock-after=false
   ```

3. **Set the correct file permissions**:
   ```bash
   chmod 700 /home/agent/.local/share/keyrings
   chmod 600 /home/agent/.local/share/keyrings/login.keyring
   ```

4. **Restart the keyring daemon** or the container. The next time the application is started, the session token will be successfully saved to the automatically unlocked virtual keyring.

## Antigravity does not start (the command exits immediately without opening any window)

### Likely cause

The Antigravity application (based on Electron) uses a single-instance lock. If a residual or zombie `antigravity` process is already running in the background (e.g., after a sudden graphical logout or crash), any new launch attempt will detect the lock, request the existing instance to focus, and immediately exit (returning the command prompt). If the existing instance is stuck, no window will ever appear.

A DBus warning may be displayed in the terminal:
```text
Failed to connect to the bus: Failed to connect to socket /run/dbus/system_bus_socket: No such file or directory
```
This warning is related to the container isolation, is harmless, and does not prevent the application from running.

### Fix

Kill all residual `antigravity` processes in the background to release the lock:

```bash
killall -9 antigravity
```

Then launch the application again normally.

## File/folder explorer error (Request ended / cannot open display)

### Likely cause

In recent versions of Electron/Chromium, applications attempt to use the XDG Desktop Portal API (`org.freedesktop.portal.FileChooser`) via DBus to show native file dialogs.

Because the Distrobox container shares the user's DBus session bus, the request wakes up the `xdg-desktop-portal-gtk.service` on the host side for the AI user. However, this systemd service starts **on the host** (outside the container) where it cannot access the Wayland socket directly, resulting in a `cannot open display:` error and aborting the request (`Request ended (non-user cancelled)` error).

### Automatic handling

The `agent-ia-enter` launcher (used by `ai`) and the default AI user configuration in `setup-agent-ia-env.sh` handle this scenario automatically:
- Whenever a Wayland session is active, `agent-ia-enter` starts `xdg-desktop-portal-gtk` in the background inside the container before executing the requested command.
- The `~/.bashrc` and `~/.bash_profile` files of the AI user also include this check for interactive sessions.

### Manual restart if needed

If the portal was stopped or needs to be restarted manually:

```bash
# From the host session (recommended):
ai --bg /usr/lib/xdg-desktop-portal-gtk -r

# Or from inside the container:
nohup /usr/lib/xdg-desktop-portal-gtk -r >/dev/null 2>&1 &
```

You can verify that the service is listening on the D-Bus bus with:

```bash
dbus-send --session --dest=org.freedesktop.DBus --type=method_call --print-reply /org/freedesktop/DBus org.freedesktop.DBus.ListNames | grep "impl.portal.desktop.gtk"
```

## When to stop debugging and switch to a VM

If you find yourself adding endless exceptions, mounts, or workarounds to make unreliable tools function, the architecture is moving outside its intended scope. At that stage, a dedicated VM is more appropriate.

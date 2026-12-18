# Unified Multi-Desktop Layer (`container/desktops/`)

Self-contained Layer 2 target (`d_target=desktops`) that co-installs **GNOME Flashback**
(default) and **LXQt** (X11) in a single image on top of `browser`, along with the runtime
system dependencies needed by the `$HOME` agent and tool installers (`bubblewrap` for
Codex Desktop, `gnome-keyring` for Claude Desktop, `libxkbcommon-x11-0` for OpenCode
Desktop, and `python3-tk` for Open Terminal desktop tools). Pair it with the `$HOME` GUI
app installers (`install_*_desktop`) and sequential shared homes (`d_home_name`) to run
multiple desktops and agent apps from one image.

## Prebuilt image (GHCR)

The [Release Unified Desktops Image](../../.github/workflows/release-desktops-image.yml)
workflow builds and publishes a multi-arch (`amd64` and `arm64`) Ubuntu 26.04 image:

- `ghcr.io/edswarthout/vnc-desktop-ubuntu:desktops-2604`

```bash
source env.rc
d_target=desktops d_pull
d_select 1; d_target=desktops d_run
d_target=desktops d_exec install_antigravity_desktop   # or install_claude_desktop, install_codex_desktop, ...
```

## Supported distros

| Distro | Stage | Bundled desktops | Default |
|---|---|---|---|
| `ubuntu` (26.04) | `ubuntu` | `gnome` (Flashback), `lxqt` (2.x / Qt 6) | `gnome` |
| `nvpt`, `nvjax`, `nvcdl` (NGC Ubuntu 24.04) | `desktops-ubuntu24` | `gnome` (Flashback), `lxqt` (1.4 / Qt 5) | `gnome` |

## Build and run

```bash
source env.rc

# Ubuntu 26.04
d_target=desktops d_build
d_target=desktops d_select 1
d_target=desktops d_run                   # starts GNOME Flashback (or saved choice)
d_target=desktops d_desktop=lxqt d_run    # override for this run to LXQt

# NVIDIA NGC PyTorch (same pattern for nvjax / nvcdl)
d_distro=nvpt d_target=desktops d_build
d_distro=nvpt d_target=desktops d_select 1
d_distro=nvpt d_target=desktops d_run
```

## Switching desktops

- **At boot:** pass `d_desktop=gnome` or `d_desktop=lxqt` to `d_run` (sets `VNC_DESKTOP` in
  the container environment).
- **Inside the desktop:** open **System → Switch Desktop Environment** or run
  `vnc-switch-desktop`:
  ```bash
  vnc-switch-desktop --list           # list installed desktops
  vnc-switch-desktop --now lxqt       # save and switch the active VNC session immediately
  vnc-switch-desktop --save-only gnome # save to ~/.config/vnc-desktop/desktop for next restart
  ```
- **Resolution order** (`/usr/local/bin/vnc-session`):
  1. Live switch target (`~/.config/vnc-desktop/restart-session`, written by `vnc-switch-desktop --now`)
  2. `VNC_DESKTOP` env var (from `d_desktop=<de> d_run`)
  3. `~/.config/vnc-desktop/desktop` (persisted in `$HOME`)
  4. `/etc/vnc-desktop/default-desktop` (`gnome`)

Live switching runs each desktop in its own process group (`setsid`) and swaps the desktop
session on the existing Xvnc server via `SIGUSR1` without disconnecting VNC/noVNC clients
or restarting the container. Normal logout (or `SIGTERM`) still exits `vnc-session` and stops
the container.

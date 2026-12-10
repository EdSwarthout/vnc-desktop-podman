# vnc-desktop-podman: Agent and Distro Desktops - No Root

**vnc-desktop-podman** runs complete Linux desktops in rootless podman containers that
you can reach from a VNC client, a browser tab or SSH. Each one comes with Google Chrome,
a full developer toolbox, nested podman and installers for coding-agent CLIs, so it
works as a sandbox where an AI agent (or you) can browse, build, run containers and
use GUI apps without access to the host.

**Documentation:** browse on [GitHub Pages](https://edswarthout.github.io/vnc-desktop-podman/), or read the
[user guide](docs/README.md) (setup, every image and option, and day-to-day use),
[FAQ](docs/FAQ.md),
[NVIDIA NGC getting started](docs/NVIDIA-NGC-Getting-Started.md) (GPU desktops and
Antigravity), and [screenshots](docs/Desktop-Screenshot-Examples.md) (each desktop as
it first comes up).

## Pick a distro, pick a desktop

Images build in three layers: a **distro** (`base` → `vnc` → `browser`), a
**desktop** on top of it, and optionally an **agent desktop** on top of that.

| Distro | X11 desktops | Wayland desktops |
|--------|--------------|------------------|
| Ubuntu 26.04 | XFCE, LXQt, GNOME Flashback, KDE Plasma 6, MATE, Cinnamon, unified `desktops` (GNOME + LXQt) | labwc, GNOME Shell 50 |
| Debian 13 | GNOME Shell 48 | — |
| Fedora 45 | XFCE, LXQt | — |
| Arch Linux | Openbox | labwc, Hyprland |
| NVIDIA NGC PyTorch, JAX & CUDA-DL (Ubuntu 24.04) | LXQt, GNOME Flashback, unified `desktops` (+ Antigravity), with GPU | — |

Pick one with two variables: `d_distro=fedora d_target=lxqt d_run`. Every
distro/desktop pair gets its own image tag, instance name, ports and home directory,
so you can run several side by side and trying a new one doesn't touch the others.
Ubuntu, Debian, Fedora and NVIDIA's build for amd64 and arm64. The NVIDIA ones build
their `browser` base straight on NVIDIA's NGC PyTorch (`d_distro=nvpt`), JAX
(`d_distro=nvjax`), and CUDA-DL (`d_distro=nvcdl`) images, with Dropbear SSH, `uv`, and
`lxqt`, `gnome` (Flashback), `lxqt-antigravity`, and `gnome-antigravity` layered on top.

## Wayland, too, even without a GPU

The Wayland desktops use the CPU by default. **labwc** runs on wlroots' headless
backend and is served by `wayvnc`. **GNOME Shell 50** needs systemd-logind and has no
X11 session, so it runs headless with stand-in logind and session-manager services,
and its gnome-remote-desktop output is shown on the VNC display through `xfreerdp3`
(it is also reachable over RDP). With `d_dri_render=auto`, the compositors use an
Intel or AMD render node instead. **Hyprland** needs one, so it runs nested inside a
headless labwc.

## Agent desktops, ready to go

Ready-made images add an AI agent's desktop app to a desktop:

- **OpenCode** Desktop and its terminal UI
- **Google Antigravity** App and Python SDK
- **ChatGPT desktop with Codex** (preview)
- **Claude desktop app** (beta)
- **Grok (`gnome-grok`)**: Cursor editor and xAI Python SDK (`xai-sdk`)

Multi-arch builds of the Ubuntu GNOME agent desktops and the NVIDIA NGC (`nvpt`, `nvjax`,
`nvcdl`) `gnome-antigravity` images are published to GHCR (`d_pull`). Every
`browser` image also includes installers for **Claude Code, Antigravity CLI, OpenCode,
Codex CLI, Grok and T3 Code**. They install into your home directory and update
themselves, so they are not tied to an image rebuild.

## Built for agents that test their own work

- **Nested rootless podman** works in every image, so an agent can build this repo
  and start a desktop inside its desktop.
- **`d_screenshots` and `d_test`** build targets on throwaway instances, take
  screenshots, and check nested podman, screen locking and Wayland pointer input,
  printing `ok`/`FAIL` for each check.
- A **`devtools` image** adds Chrome Canary, `chrome-devtools-mcp`, Playwright MCP,
  Puppeteer, Playwright and Lighthouse. `d_chrome_mcp` connects an agent to Chrome
  in an instance without publishing the DevTools port.

## Safe by default

- **No general root.** Podman is rootless, and the container user has no general `sudo`.
  The only commands it may run as root are a boot-time sub-ID fixer and `vnc-pkg`.
- **`vnc-pkg install|remove|upgrade`** works with apt, dnf and pacman. It accepts
  only strictly validated repository package names (no flags, files or URLs).
  `d_commit` saves the result as the instance's own image, and `d_run` uses that
  image from then on.
- **The VNC password never enters the container environment.** It is passed in a
  mode-600 file, converted on first boot and then deleted.
- **No screen locking on any desktop**, because a user with no password could never
  unlock it. `tests/lock.sh` checks this on every desktop.
- **noVNC serves HTTPS** with a self-signed or mkcert certificate, and `d_bind=127.0.0.1`
  keeps all ports on localhost.
- **SSH, keys only.** Every image runs a Dropbear SSH server as the container user.
  `d_ssh=1 d_run` publishes it on the VNC port + 1000, `d_ssh_enroll` authorizes your
  key and `d_ssh` logs in; passwords and root are refused, and SFTP and `scp` work.
  See [Run an instance](docs/README.md#run-an-instance).

## Your home survives rebuilds

Each instance's home is a host directory, not part of the image. You can rebuild or
switch images as often as you like: the browser profile, settings, SSH keys and agent
CLIs stay. Package downloads go to per-distro caches (which can be shared over NFS),
so rebuilds are fast and each package is downloaded only once on your network.

## Getting started

Needs a Linux host (amd64 or arm64) with rootless podman.

**Build locally** (Ubuntu 26.04 LXQt):

```bash
printf 'export VNC_PASSWORD=yourpass\n' > .env && chmod 600 .env
source env.rc                              # load the d_* helpers
mkdir -p "$d_dir/apt-cache-ubuntu/archives"
d_0 && d_build                             # pull Ubuntu 26.04, build the LXQt desktop
d_select 1; d_run                          # start instance u26-lxqt-6901
d_novnc                                    # open it in your browser
```

**Or pull a prebuilt GNOME agent desktop from GHCR** (no local build):

```bash
printf 'export VNC_PASSWORD=yourpass\n' > .env && chmod 600 .env
source env.rc
d_target=gnome-opencode d_pull             # also: gnome-antigravity, gnome-claude, gnome-codex
d_select 1; d_target=gnome-opencode d_run  # start instance u26-gnome-oc-7151
d_target=gnome-opencode d_novnc            # open it in your browser
```

Prebuilt images use container user `ed` (`1001:1001`); see
[Prebuilt images (GHCR)](docs/README.md#prebuilt-images-ghcr) if your host UID/GID
differs, and [One-time setup](docs/README.md#one-time-setup) for the data directory,
shared package caches and other settings.

VNC traffic is unencrypted, so use it on a trusted LAN, or bind to localhost and use
an SSH tunnel. For why the project exists, see
[A full Linux desktop for your AI agent, in a rootless container](docs/Advantages-article.md).
Apache 2.0 ([LICENSE](LICENSE)).

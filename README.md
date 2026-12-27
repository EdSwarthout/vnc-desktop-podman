# vnc-desktop-podman: Linux & Agent Desktops — No Root

**vnc-desktop-podman** runs complete Linux desktops in rootless podman containers that
you can reach from a VNC client, a browser tab, or SSH. Every desktop image comes with
Google Chrome, a full developer toolbox, nested rootless podman, and `$HOME` installers
for coding-agent CLIs and desktop apps, so it works as a sandbox where an AI agent (or
you) can browse, build, run containers, and use GUI apps without access to the host.

**Documentation:** browse on [GitHub Pages](https://edswarthout.github.io/vnc-desktop-podman/), or read the
[user guide](docs/README.md) (setup, every image and option, and day-to-day use),
[FAQ](docs/FAQ.md),
[NVIDIA NGC getting started](docs/NVIDIA-NGC-Getting-Started.md) (GPU desktops and
Antigravity), [Unified desktops](container/desktops/README.md), and
[screenshots](docs/Desktop-Screenshot-Examples.md).

## Start with one image: Unified `desktops`

For standard (non-NGC) Linux desktops, a single **Unified `desktops` image**
(`d_target=desktops`, Ubuntu 26.04, amd64 and arm64) is usually all you need:

- **Two desktops in one image:** **GNOME Flashback** (default) and **LXQt** (X11).
  Pick one at boot (`d_desktop=lxqt d_run`), or switch live inside the running session
  via **System → Switch Desktop Environment** (`vnc-switch-desktop --now lxqt`) without
  stopping the container or dropping VNC clients.
- **Install only the agents and apps you want into `$HOME`:** instead of maintaining
  and pulling separate multi-gigabyte images per Electron app, run the bundled
  `install_*` scripts once inside your container. They unpack into `~/.local/` without
  root, add desktop menu entries, persist across image rebuilds and shared homes
  (`d_home_name`), and update in place without waiting for an image rebuild.
- **Ready for agent desktops out of the box:** the `desktops` image includes the
  runtime system dependencies needed by the `$HOME` agent and tool installers
  (`bubblewrap`, `gnome-keyring`, `libxkbcommon-x11-0`, and `python3-tk`), and
  `container/cli-installers/` is overlaid automatically on `d_pull` and `d_build` so
  pulling the latest repo updates your installers without rebuilding the desktop.

- **Need host files in an independent desktop?** Use `d_target=desktops-host`
  ([Host-mounted desktops](container/desktops-host/README.md)), thinly layered on
  `desktops`: it mounts your host `$HOME` at `/host/home` (`~/host-home`) plus any
  directories in `d_host_mounts=(...)`, while keeping the container desktop's own `$HOME`
  (configs, browser profile, nested podman, and SSH keys) completely isolated from the
  host.

## Install agent desktops, CLIs, and tools into `$HOME`

Run any of these inside the container (in a terminal or via `d_exec`). Scripts follow
`install_<type>_<name>` (`app`, `browser`, `cli`, `server`; `desktop` is reserved for
Desktop Environments, and `agy` is used for user-entered Antigravity commands). All GUI
app installers support **amd64 and arm64**, add container-safe launchers (`--no-sandbox`,
`--password-store=basic`, conditional `--use-angle=swiftshader`), and accept
`--uninstall` (keeping `~/.config/`).

| Type | Installers |
|------|------------|
| **Apps (`install_app_*`)** | `install_app_agy` (Antigravity App + Python SDK in `~/.local/opt/agy-venv`), `install_app_claude`, `install_app_codex`, `install_app_opencode`, `install_app_cursor` (`--xai-sdk` optional), `install_app_podman` (Podman Desktop), `install_app_tether` (Open WebUI Tether) |
| **CLIs (`install_cli_*`)** | `install_cli_claude` (Claude Code), `install_cli_agy` (Antigravity CLI), `install_cli_opencode`, `install_cli_codex`, `install_cli_grok` |
| **Browsers (`install_browser_*`)** | `install_browser_helium` (Helium browser) |
| **Servers (`install_server_*`)** | `install_server_openterminal` (Open WebUI Open Terminal server), `install_server_t3code` (T3 Code — local web server controlling coding-agent CLIs) |

## NVIDIA NGC GPU desktops

For GPU-accelerated ML work, prebuilt multi-arch (`amd64` and `arm64`) **NVIDIA NGC**
images layer directly onto NVIDIA's NGC PyTorch (`d_distro=nvpt`), JAX
(`d_distro=nvjax`), and CUDA-DL (`d_distro=nvcdl`) images with Dropbear SSH, `uv`,
pinned `/etc/pip/constraint.txt`, and `gnome-antigravity` ready to go on GHCR
(`d_distro=nvpt d_target=gnome-antigravity d_pull`). You can also build NGC `desktops`,
`gnome`, or `lxqt` locally. See the
[NVIDIA NGC Getting Started guide](docs/NVIDIA-NGC-Getting-Started.md).

## Other distros, Wayland, and baked images (local build)

If you want another distro, a Wayland compositor, Chrome automation, or a single-purpose
baked image, build any target locally with `d_distro=<distro> d_target=<target> d_build`:

| Distro | X11 desktops | Wayland desktops |
|--------|--------------|------------------|
| Ubuntu 26.04 | Unified `desktops` (GNOME + LXQt), XFCE, LXQt, GNOME Flashback, KDE Plasma 6, MATE, Cinnamon | labwc, GNOME Shell 50 |
| Debian 13 | GNOME Shell 48 | — |
| Fedora 45 | XFCE, LXQt | — |
| Arch Linux | Openbox | labwc, Hyprland (needs `/dev/dri`) |
| NVIDIA NGC (`nvpt`, `nvjax`, `nvcdl`) | Unified `desktops` (GNOME + LXQt), LXQt, GNOME Flashback (+ `*-antigravity`) | — |

Wayland desktops (`labwc`, `gnomewl`) run on CPU by default and use an Intel/AMD render
node with `d_dri_render=auto`. The `devtools` target adds Chrome Canary,
`chrome-devtools-mcp`, Playwright MCP, Puppeteer, Playwright, and Lighthouse. Single-agent
baked images (`<desktop>-{antigravity,claude,codex,opencode,grok}`) also remain
available to build locally.

## Built for agents that test their own work

- **Nested rootless podman** works in every image, so an agent can build this repo
  and start a desktop inside its desktop.
- **Sequential shared homes (`d_home_name=work`)** let one home directory—with your
  projects, browser profile, and installed `~/.local/` apps—move cleanly across
  desktops and distros without profile conflicts (`d_run` refuses concurrent mounts).
- **`d_screenshots` and `d_test`** build targets on throwaway instances, take
  screenshots, and check nested podman, screen locking, and Wayland pointer input.

## Safe by default

- **No general root.** Podman is rootless, and the container user has no general `sudo`.
  The only root-permitted commands are a boot-time sub-ID fixer and `vnc-pkg`.
- **`vnc-pkg install|remove|upgrade`** wraps apt, dnf, and pacman with strict package
  name validation; `d_commit` saves changes to the instance's image.
- **VNC passwords never enter the container environment.** Passed via a mode-600 file,
  converted on first boot, and deleted.
- **No screen locking** on any desktop (verified by `tests/lock.sh`).
- **HTTPS noVNC & localhost binding** (`d_bind=127.0.0.1`).
- **Key-only Dropbear SSH** (`d_ssh=1 d_run`, `d_ssh_enroll`, `d_ssh`; passwords and
  root refused).

## Getting started

Needs a Linux host (amd64 or arm64) with rootless podman.

**Pull the prebuilt Unified `desktops` image from GHCR** (no local build):

```bash
printf 'export VNC_PASSWORD=yourpass\n' > .env && chmod 600 .env
source env.rc
d_target=desktops d_pull                   # pulls vnc-desktop-ubuntu:desktops-2604 + overlays installers
d_select 1; d_target=desktops d_run        # starts u26-desktops-6901 (GNOME Flashback; add d_desktop=lxqt for LXQt)
d_target=desktops d_novnc                  # open it in your browser
```

Then install whichever agent apps or CLIs you want inside the instance (from a desktop
terminal or from the host with `d_exec`):

```bash
d_target=desktops d_exec install_cli_claude
d_target=desktops d_exec install_app_agy
```

**Or build locally** (with shared apt cache):

```bash
printf 'export VNC_PASSWORD=yourpass\n' > .env && chmod 600 .env
source env.rc
mkdir -p "$d_dir/apt-cache-ubuntu/archives"
d_0 && d_target=desktops d_build
d_select 1; d_target=desktops d_run
d_target=desktops d_novnc
```

Prebuilt images use container user `ed` (`1001:1001`); see
[Prebuilt images (GHCR)](docs/README.md#prebuilt-images-ghcr) if your host UID/GID
differs, and [One-time setup](docs/README.md#one-time-setup) for the data directory,
shared package caches, and `.env` options.

VNC traffic is unencrypted, so use it on a trusted LAN, or bind to localhost and use
an SSH tunnel. For why the project exists, see
[A full Linux desktop for your AI agent, in a rootless container](docs/Advantages-article.md).
Apache 2.0 ([LICENSE](LICENSE)).

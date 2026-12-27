# vnc-desktop-podman user guide

A rootless-podman container that runs a Linux desktop over VNC/noVNC, with Google Chrome
(Chromium on Arch), nested rootless podman, and installers for Claude Code and other
coding-agent CLIs. Distros and their desktops:

| Distro | Desktops |
|--------|----------|
| Ubuntu 26.04 | XFCE, LXQt, GNOME Flashback, KDE Plasma, MATE, Cinnamon; Wayland: labwc, GNOME Shell ([Wayland desktops](#wayland-desktops)) |
| Debian 13 (trixie) | GNOME Shell |
| Fedora 45 | XFCE, LXQt |
| Arch Linux | Openbox; Wayland: labwc, Hyprland (GPU only); with Chromium |

On top of a desktop there are [agent desktops](#agent-desktops):
[OpenCode](../container/opencode/README.md), [Google Antigravity](../container/antigravity/README.md),
[Codex](../container/codex/README.md), and the [Claude desktop app](../container/claude/README.md), and there is
an image for [Chrome automation](../chrome/README.md). Smaller stages (headless, or VNC
with just an xterm, with or without the browser) come from each distro's own
`Containerfile`. Each instance keeps its home directory on the host, so settings,
browser profile and tools installed there survive rebuilds.

Overview: [the project README](../README.md). Why use it: [A full Linux desktop for your AI agent, in a rootless container](Advantages-article.md).

**Contents:** [Requirements](#requirements) · [One-time setup](#one-time-setup) · [Images](#images) ([Desktops](#desktops), [Wayland](#wayland-desktops), [Agent desktops](#agent-desktops), [Prebuilt images](#prebuilt-images-ghcr), [Distros](#distros), [CLI installers](#cli-installers)) · [Run an instance](#run-an-instance) · [Connect](#connect-to-the-desktop) ([mkcert](#trusted-novnc-certificate-mkcert)) · [Inside the container](#inside-the-container) · [Day-to-day](#day-to-day) · [Quick reference](#quick-reference)

| File            | Purpose                                                       |
|-----------------|---------------------------------------------------------------|
| `container/`    | What the images are built from (you normally don't touch it): |
| `container/deb/`, `fedora/`, `archlinux/` | `Containerfile` with the distro's stages `base` → `vnc` → `browser` (`deb/` is shared by Ubuntu and Debian; see [Images](#images)) |
| `container/xfce/`, `lxqt/`, `gnome/`, `kde/`, `mate/`, `cinnamon/`, `openbox/`, `labwc/`, `gnomewl/`, `hyprland/` | Desktops: a `Containerfile` with one stage per distro that has the desktop, built on that distro's `browser` (`labwc/`, `gnomewl/`, and `hyprland/` also have their session scripts, configs, or hooks) |
| `container/desktops/` | Unified multi-desktop target (`d_target=desktops`, Ubuntu & NVIDIA NGC): co-installs GNOME Flashback + LXQt (X11) with `d_desktop=gnome\|lxqt` and live `vnc-switch-desktop` ([README](../container/desktops/README.md)) |
| `container/desktops-host/` | Host-mounted multi-desktop target (`d_target=desktops-host`, thinly layered on `desktops`): mounts host `$HOME` at `/host/home` (`~/host-home`) + `d_host_mounts=(...)` while keeping the container desktop's own `$HOME` isolated ([README](../container/desktops-host/README.md)) |
| `container/opencode/`, `antigravity/`, `claude/`, `codex/`, `grok/` | [Agent desktops](#agent-desktops): a `Containerfile` with one stage per distro, built on a desktop, and a README |
| `container/chrome/` | `devtools`: a `Containerfile` and `install_chrome_devtools`, Ubuntu's `gnome` + Chrome Canary and browser tools |
| `container/cli-installers/` | `$HOME` installers named `install_<type>_<name>`: `cli` (`install_cli_{claude,agy,opencode,codex,grok}`), `app` (`install_app_{podman,agy,opencode,codex,cursor,claude,tether}`), `browser` (`install_browser_helium`), and `server` (`install_server_{openterminal,t3code}`), plus the overlay stage (`Containerfile`, `env.rc`: `d_build_cli_installers`, `d_cli_installers`) that puts them in `/usr/local/bin` on every image you `d_build` or `d_pull` (see [CLI installers](#cli-installers)) |
| `container/start.sh` | Container entrypoint (all images): first-boot setup, starts the VNC session if the stage has one |
| `container/sshd/` | User SSH server (Dropbear on port 2222, keys only, in every `base` stage): `sshd-start.sh`, `sshd-setup`, `session-env.sh`, and `env.rc` (`d_ssh`, `d_ssh_enroll`) |
| `container/nvidia/` | NVIDIA NGC distros (`d_distro=nvpt`, `nvjax`, `nvcdl`): a `Containerfile` building each distro's `browser` base (stage `nvidia`: TigerVNC/noVNC, Chrome, Dropbear SSH, `uv`, nested podman and `vnc-pkg`; then `nvpt`, `nvjax`, `nvcdl`) and `env.rc` (tables, `d_gpu`, `d_nvidia_shm_size`); `lxqt`, `gnome` and `*-antigravity` layer on top; see [Distros](#distros) |
| `container/user-files/` | Generic `user_files.tar` overlay stage (`Containerfile` and `env.rc`: `d_build_user_files`, `d_user_files=1\|PATH`) for customizing pulled or built images without rebuilding |
| `container/vnc-pkg` | `/usr/local/sbin/vnc-pkg` (sudo-allowed) + `/usr/local/bin/vnc-pkg` wrapper: upgrade, install, or remove repo packages inside an instance |
| `container/vncserver-wrapper` | `/usr/local/bin/vncserver` in every `vnc` stage: runs the VNC X server and the session in the foreground |
| `container/vnc-wayland` | `/usr/local/bin/vnc-wayland` in `labwc` and `hyprland`: runs the compositor and `wayvnc` in the foreground, in place of `vncserver` |
| `container/nested-subids` | Fits nested podman's sub-IDs to the container at boot (all images) |
| `user_files/` | Your files for new homes (`common/` + `<distro>/`, not in git; overlaid by `d_build_user_files`, see [below](#run-an-instance)) |
| `chrome/`       | Chrome automation: `env.rc` (`d_chrome`, `d_chrome_mcp`, `d_devtools`, sourced by the top-level `env.rc`), `search_screenshot.py`, [playwright.md](../chrome/playwright.md), and a [README](../chrome/README.md) of the options |
| `tests/`        | `tests.sh` (nested podman checks), `screenshot.sh` (desktop screenshot), `lock.sh` (the screen can't be locked), `wayvnc_pointer.sh` / `rfb_pointer.py` (Wayland pointer updates), `shellcheck.sh` (ShellCheck lint), `doc_paths.sh` (doc path/link check), `test_env.sh` (`env.rc` unit tests) |
| `docs/`         | This guide; [FAQ](FAQ.md); [NVIDIA NGC getting started](NVIDIA-NGC-Getting-Started.md); [screenshots](Desktop-Screenshot-Examples.md) of each desktop; [article](Advantages-article.md) on the advantages |
| `env.rc`        | Shell helpers (`d_0`, `d_pull`, `d_build`, `d_build_fresh`, `d_select`, `d_info`, `d_run_new`, `d_run`, `d_run_cmd`, `d_vnc`, `d_novnc`, `d_rdp`, `d_ssh`, `d_ssh_enroll`, `d_logs`, `d_exec`, `d_commit`, `d_commit_watch`, `d_uncommit`, `d_all`, `d_screenshots`, `d_test`, `d_rm`; see [Quick reference](#quick-reference)) |
| `.containerignore` | Keeps `d_build`'s context (the repo root) to the files the Containerfiles copy |
| `.env`          | Your VNC password and local settings (not in git)             |
| `.env.example`  | Template of common `.env` settings with defaults commented out |

## Requirements

- Linux host, amd64 or arm64 (Arch Linux is amd64 only, and `env.rc` leaves it out on
  arm64), `podman` (rootless).
- Optional: `vncviewer` (TigerVNC) on the host for `d_vnc`; otherwise any
  browser works via noVNC.
- The container user defaults to your host username (`d_user=${USER:-ed}`) and gets
  the UID and GID of whoever runs `d_build`. `env.rc` sets `PODMAN_USERNS=keep-id`,
  which maps your host user to that same UID/GID in the container, so it owns the home
  dir. Build on each machine (or as each user) whose UID/GID differs. For another name,
  set `d_user=…` in `.env` (step 2).

## One-time setup

1. **Choose `d_dir`**, a host directory for container data (default
   `${XDG_DATA_HOME:-$HOME/.local/share}/vnc-desktop`), and set it in
   `.env` (step 2) rather than editing the default in `env.rc`.
   Everything else is derived from it:
   - `$d_dir/<instance name>` — each instance's home dir, named like the instance
     (Ubuntu's `lxqt`, instance 1 → `$d_dir/u26-lxqt-6901`; see
     [Run an instance](#run-an-instance)). Set `d_homes0[debian]=/some/dir` etc. in
     `.env` to keep a distro's homes elsewhere.
   - `${d_cache_dir:-$d_dir}/apt-cache-<distro>/archives` — downloaded packages, one cache per
     distro, meant to be shared between machines over NFS so packages are
     downloaded once. Set `d_cache_dir=/some/dir` in `.env` (defaults to `$d_dir`)
     to keep all package caches separate from instance homes (e.g. on an NFS
     mount). That's why they're mounted directories rather than a podman
     build cache, which stays local to one machine. They're all called "apt
     cache", though Fedora's holds dnf's rpms (and its repository metadata) and
     Arch's holds pacman's packages. `d_build` mounts the distro's cache on
     `/var/cache/apt-<distro>` (where the image's package manager keeps its
     downloads); `d_run` mounts every one that exists, so a build inside an
     instance uses the right one for any distro (a missing one is skipped with a
     note). A cache is named after its image's os-release ID, so the NVIDIA distros
     use `ubuntu`'s (`d_aptcache_names`). Create them:
     `mkdir -p "${d_cache_dir:-$d_dir}"/apt-cache-{ubuntu,debian,fedora,archlinux}/archives`. On the
     NFS server, export these `archives` directories, e.g.:
     ```
     /mnt/hwd23data/sw/docker/apt-cache-ubuntu/archives hwd4(rw,sync,all_squash,anonuid=1001,anongid=1001)
     /mnt/hwd23data/sw/docker/apt-cache-debian/archives hwd4(rw,sync,all_squash,anonuid=1001,anongid=1001)
     ```
     On a client, mount them at the same paths under that client's `$d_cache_dir`
     (or `$d_dir`), or set `d_aptcaches[ubuntu]=…` etc. in `.env`. Desktops,
     agent desktops and `devtools` use their distro's cache.

2. **Create `.env`** next to `env.rc` (or start from `.env.example`: `cp .env.example .env && chmod 600 .env`) with the VNC password (VNC only uses
   the first 8 characters) and your `d_dir`. `env.rc` sources it, so it can
   override any of the defaults at the top of `env.rc` (`d_dir`, `d_cache_dir`, `d_user`,
   `d_bind`, `d_distro`, `d_target`, `d_aptcaches`, `d_homes0`, `d_run_opts`,
   `d_novnc_cert`/`d_novnc_key`, see [Connect](#connect-to-the-desktop), `d_dri_render`,
   see [GPU rendering](#gpu-rendering-wayland-desktops)):
   ```bash
   cat > .env <<'EOF'
   export VNC_PASSWORD=yourpass
   d_dir=/srv/containers
   EOF
   chmod 600 .env
   ```

3. **Load the helpers** (from any directory):
   ```bash
   source /path/to/vnc-desktop-podman/env.rc
   ```
   For a shared read-only checkout (multiple users), keep your `.env` elsewhere and
   point `d_dotenv` at it before sourcing:
   ```bash
   d_dotenv=~/.config/vnc-desktop/env source /path/to/vnc-desktop-podman/env.rc
   ```

4. **Pull the base image and build** (from any directory):
   ```bash
   d_0        # podman pull docker.io/library/ubuntu:26.04
   d_build    # builds vnc-desktop-ubuntu:browser-2604, then vnc-desktop-ubuntu:lxqt-2604
   ```
   `d_distro` picks the distro (default `ubuntu`) and `d_target` what to build
   (default `lxqt`); see below. To build or run another one without editing
   `env.rc`: `d_target=xfce d_build`, `d_distro=fedora d_target=lxqt d_run`.

## Images

There are three layers, each built on the one before:

1. **The distro's stages**, in `container/<distro>/Containerfile` (`container/deb/Containerfile` for Ubuntu and Debian): `base` → `vnc` → `browser`.
2. **A desktop**, in `container/<desktop>/Containerfile`, built on the distro's `browser`.
3. **An agent desktop** `<desktop>-<agent>`, in `container/<agent>/Containerfile`, built on
   that desktop: `lxqt-opencode`, `lxqt-antigravity`, `gnome-opencode`,
   `gnome-antigravity`, `gnome-claude`, `lxqt-codex`, `gnome-codex`.

`d_target` names any of them; `d_build` builds what it's built on first. A desktop's
or agent's `Containerfile` has one stage per distro that has it, named after the
distro (`FROM … AS fedora`), so a pair that isn't there is refused. Images are
tagged `vnc-desktop-<distro>:<target>-<version>` (`vnc-desktop-ubuntu:browser-2604`,
`vnc-desktop-fedora:lxqt-45`, `vnc-desktop-ubuntu:lxqt-opencode-2604`,
`vnc-desktop-debian:gnome-13`; Arch Linux is rolling and has no version:
`vnc-desktop-archlinux:openbox`), so building one doesn't replace another, and every
one is runnable with `d_run`. The versions are `d_versions` in `env.rc`.

| Target | Adds | Session | Distros |
|--------|------|---------|---------|
| `base`    | network/debug and development tools (compilers, Python, Node, `gh`, `fd`, `fzf`, `inotifywait`, `btrfs`, `xfreerdp3`, …), editors, nested rootless podman; Dropbear SSH | none: headless, use `podman exec -it <instance> bash` or `d_ssh` | all |
| `vnc`     | TigerVNC server/viewer, noVNC | `xterm` | all |
| `browser` | Google Chrome (`--no-sandbox` wrapper; Arch: Chromium), fonts (incl. CJK, emoji) | `xterm` | all |
| `xfce`    | XFCE, `xfce4-screenshooter` | XFCE | ubuntu, fedora |
| `lxqt`    | LXQt with openbox, `screengrab`, `featherpad` | LXQt | ubuntu, fedora |
| `gnome`   | Ubuntu: GNOME Flashback (gnome-panel, metacity, nautilus); Debian: GNOME Shell; `gnome-terminal`, `gnome-screenshot` | GNOME | ubuntu, debian |
| `kde`     | KDE Plasma 6 (X11 session, `kwin-x11`), Dolphin, Konsole, System Settings, `spectacle` | Plasma | ubuntu |
| `mate`    | MATE (mate-panel, marco, caja), `mate-terminal`, `scrot` | MATE | ubuntu |
| `cinnamon` | Cinnamon (software-rendering session), Nemo, `gnome-terminal`, `scrot` | Cinnamon | ubuntu |
| `openbox` | Openbox, a bare window manager, `scrot` | Openbox | archlinux |
| `labwc` | [Wayland](#wayland-desktops): labwc (wlroots) over `wayvnc` instead of TigerVNC, `foot`, `grim`, `wtype`, Xwayland | labwc | ubuntu, archlinux |
| `hyprland` | [Wayland](#wayland-desktops): Hyprland (tiling) nested in a headless labwc, over `wayvnc`, `foot`, `fuzzel`, `grim`; **needs a GPU render node** (`d_dri_render`) | Hyprland | archlinux |
| `gnomewl` | [Wayland](#wayland-desktops): GNOME Shell 50 headless, shown on the VNC display over RDP (gnome-remote-desktop + `xfreerdp3`), Files, `gnome-terminal`, `scrot` | GNOME Shell | ubuntu |
| `lxqt-opencode` | [OpenCode](../container/opencode/README.md) Desktop and the `opencode` terminal UI | LXQt | ubuntu, fedora |
| `lxqt-antigravity` | [Google Antigravity](../container/antigravity/README.md) App and Python SDK | LXQt | ubuntu, fedora |
| `gnome-opencode` | the same as `lxqt-opencode` | GNOME Flashback | ubuntu |
| `gnome-antigravity` | the same as `lxqt-antigravity` | GNOME Flashback | ubuntu |
| `gnome-claude` | the [Claude desktop app](../container/claude/README.md) (`claude-desktop`, beta) | GNOME Flashback | ubuntu |
| `lxqt-codex` | [ChatGPT desktop app with Codex](../container/codex/README.md) | LXQt | ubuntu, fedora |
| `gnome-codex` | the same as `lxqt-codex` | GNOME | ubuntu, debian |
| `devtools` | [Chrome automation](../chrome/README.md): Chrome Canary, MCP servers, Puppeteer, Playwright, Lighthouse | GNOME Flashback | ubuntu |

[Desktop screenshot examples](Desktop-Screenshot-Examples.md) has a screenshot of each desktop as it first comes up. A
home dir works with any image: the session comes from the image
(`/usr/local/bin/vnc-session`), not the home. No desktop can lock its screen: the
user has no password to unlock it with.

### Desktops

Ubuntu's `gnome` is GNOME Flashback, GNOME's classic X11 desktop, not GNOME Shell:
the GNOME Shell in Ubuntu 26.04 is Wayland-only and needs systemd-logind, so it
can't run as a session on the VNC X server. There is no `gnome-session` either, so
the user menu's **Log Out** does nothing: to end the session (and stop the
container) use **Applications → System Tools → Log Out (stop the container)**, or
`podman stop`.

Debian's `gnome` is **GNOME Shell**: GNOME 48 still has an X11 session. It starts
without systemd, given a stand-in system D-Bus (with no services on it, so GNOME
logs warnings about logind, polkit, UPower etc.). **Power Off → Log Out…** in the
top-right menu ends the session and stops the container (shown although there's
only one user). Screen locking is impossible (no screen shield without GDM). The
dash has Chrome, Files and Terminal.

`kde` runs Plasma's X11 session (`startplasma-x11`), with locking switched off,
both the idle timer and by hand. It is the largest image, about 0.8 GB more than
`browser`. `cinnamon` runs Cinnamon's software-rendering session (`cinnamon2d`), as
there is no GPU behind the VNC display; its screensaver is not run at all.

Fedora's `xfce` and `lxqt` install the desktops' parts by name, not Fedora's
desktop groups (which bring a display manager, NetworkManager, abrt and more), and
no screen locker.

`openbox` (Arch) starts with one xterm on an empty background. Right-click the
background for the menu: **Terminal**, **Chromium**, the window list, and **Exit**,
which ends the session and stops the container. There is no panel. A
`~/.config/openbox/menu.xml` of your own replaces the image's menu; a
`~/.config/openbox/autostart` runs in addition to the image's.

**Unified `desktops` target (`d_target=desktops`):** on Ubuntu 26.04 and the NVIDIA NGC
distros (`nvpt`, `nvjax`, `nvcdl`), `container/desktops/` co-installs **GNOME Flashback**
(default) and **LXQt** (X11) in a single image on top of `browser`. Pick a desktop at boot
with `d_desktop=lxqt d_run` (or `d_desktop=gnome`), or switch live inside the running
session via **System → Switch Desktop Environment** (`vnc-switch-desktop --now lxqt`,
persisted in `~/.config/vnc-desktop/desktop`) without stopping the container or dropping
VNC clients. Pair with the [`$HOME` GUI installers](#cli-installers) and shared homes
(`d_home_name`) to run multiple desktops and GUI apps from one image. See
[container/desktops/README.md](../container/desktops/README.md).

**Host-mounted `desktops-host` target (`d_target=desktops-host`):** thinly layered on
`desktops` (Ubuntu 26.04 and NVIDIA NGC `nvpt`/`nvjax`/`nvcdl`), `container/desktops-host/`
mounts the host's `$HOME` at `/host/home` (linked at `~/host-home`, `rw` or `ro`) plus any
extra host directories listed in `d_host_mounts=(/data /srv/models:/models:ro)`, while
keeping the container's `/home/$USER` on its own isolated instance volume so GNOME
Flashback, LXQt, Chrome, keyrings, and nested Podman never disturb the host desktop. See
[container/desktops-host/README.md](../container/desktops-host/README.md).

### Wayland desktops

Three desktops are Wayland compositors rather than X sessions: `labwc` (Ubuntu, Arch),
`gnomewl` (Ubuntu) and `hyprland` (Arch). `labwc` and `gnomewl` render on the CPU by default
(no `/dev/dri` needed), on amd64 and arm64 (Arch: amd64 only), or on a GPU render node
([below](#gpu-rendering-wayland-desktops)); Wayland apps (Chrome with
`--ozone-platform=wayland`, Electron apps) run natively and X apps through Xwayland.

`labwc` runs the [labwc](https://labwc.github.io/) stacking compositor on wlroots'
headless backend, shown by **`wayvnc`** on the same port 5901 (and noVNC) in place of
TigerVNC. No panel: right-click the background for the menu (**Terminal** (foot),
**Google Chrome** (Chromium on Arch), **Exit**, which ends the session and stops the
container);
Super+Return opens a terminal. wayvnc has no classic VNC password: **log in with user
name + password**, the container user and the VNC password. noVNC asks for both
(open it over **HTTPS** from other machines: [Connect](#connect-to-the-desktop));
`d_vnc` passes them to TigerVNC 1.13+ (`VNC_USERNAME`/`VNC_PASSWORD` in the viewer's
environment only), which shows a "server key fingerprint" on first connect. Older
viewers without RSA-AES can't connect. On first boot `start.sh` keeps the whole
password in `~/.config/tigervnc/passwd.plain` (mode 600; TigerVNC's `passwd` keeps
only 8 characters); a nested instance, which has only its parent's `passwd`, uses
its first 8. Arch's labwc package gives `/usr/bin/labwc` the file capability
`cap_sys_nice`, which a nested container can't grant (labwc wouldn't start): a pacman
hook in the image strips it, including after `vnc-pkg upgrade`.

The Arch Wayland desktops (`labwc`, `hyprland`) rebuild Arch's wayvnc library (neatvnc
1.0.3) with an upstream fix it lacks: built with nettle 4.0, it aborted when a client
picked Apple's DH, noVNC's only login method for wayvnc. A `vnc-pkg upgrade` that brings a
new neatvnc puts Arch's library back; if that one still lacks the fix, noVNC can't log in
until the image is rebuilt (`d_vnc` can). If wayvnc dies, `vnc-wayland` restarts it:
clients reconnect, the desktop keeps running.

`hyprland` (Arch) runs [Hyprland](https://hypr.land/), a tiling compositor, **on a GPU
render node only** (`d_dri_render=auto d_run`; without one `d_run` refuses it): Hyprland
can't render headless by itself, so it runs nested in a headless labwc on the node, as
that labwc's only, maximized window, and wayvnc shows Hyprland. Keys: **Super+Return**
(or Super+Q) a terminal (foot), **Super+R** launcher (fuzzel), **Super+B** Chromium,
**Super+C** close, **Super+F** fullscreen, **Super+V** float, Super+1…0 workspaces,
**Super+Shift+E** (or Super+M) exit, which ends the session and stops the container.
The config is `/etc/vnc-hyprland/hyprland.lua` (Hyprland 0.57 reads Lua only); a
`~/.config/hypr/hyprland.lua` of your own replaces it. From `d_exec -s`, run
`hyprctl -i 0 …` (only Hyprland's own children have its instance signature).

`gnomewl` is **GNOME Shell 50** (Ubuntu's own, Wayland-only) running headless, with
gnome-remote-desktop mirroring its screen over RDP, and a full-screen `xfreerdp3` on
the usual VNC display showing it: an RDP-in-VNC bridge, all inside the container. So
noVNC, `d_vnc` and the VNC password work as on the X desktops. GNOME's
`gnome-session` needs systemd, so the session starts the Shell and the settings
daemons itself, with stand-ins for logind and the session manager. **Log Out** /
**Power Off** in the top-right menu end the session and stop the container. Screen
locking is impossible (no screen shield without GDM). It's heavier than the others:
about 1.3 GB RAM and 370 threads idle. Logs are in `~/.cache/vnc-desktop/gnomewl/`.

**RDP (`gnomewl`):** with `d_rdp=1` (in `.env` or per command) `d_run` also publishes
the instance's RDP port, **7450+N** (respecting `d_bind`), and `d_rdp` connects
`xfreerdp3` to it, logged in as the container user with
`~/.config/vnc-desktop/rdp-pass` (the VNC password, written on first boot; a random
one in a nested instance), passed on its stdin. Any RDP client works: **turn its
clipboard off** (`xfreerdp3 -clipboard`): a client with the clipboard on makes
gnome-remote-desktop abort (its FUSE clipboard can't mount in a container), which
drops every client for about 2 seconds until it restarts. RDP clients see the same
screen as the VNC ones.

#### GPU rendering (Wayland desktops)

On a host with an Intel or AMD GPU (Mesa), `d_dri_render` passes one GPU render node to
the instance and the compositor renders on it: labwc with OpenGL ES (gles2) instead of
pixman, gnomewl's mutter with its GBM renderer, Hyprland (which needs one) through its
labwc parent. It's off by default.
- `d_dri_render=auto` (in `.env` or per command) picks the first Intel or AMD render
  node in `/dev/dri`. It skips NVIDIA's, which has no Mesa driver: on an NVIDIA-only
  host such as the DGX Spark the desktops keep rendering on the CPU.
- `d_dri_render=/dev/dri/renderD128` passes that node. Check which GPU a node is
  first (`cat /sys/class/drm/renderD128/device/vendor`: `0x8086` Intel, `0x1002` AMD,
  `0x10de` NVIDIA): on a host with two GPUs the numbering isn't fixed.

`d_run` adds `--device <node> --group-add keep-groups`, so the instance keeps the host
user's supplementary groups for access to the node: the host user must be able to
open it (`render` group, usually), and podman must use crun. It never passes
`/dev/dri/card*` (the host's displays) or all of `/dev/dri`. Several instances can
share one node, and a nested instance can pass on the node its parent has
(`d_dri_render=auto` there too). It applies when `d_run` creates the container: run
`d_run` again after changing it. The X desktops don't use it (Xvnc renders on the CPU).
To check: `podman logs <instance> | grep renderer` (labwc), or
`d_exec sh -c 'ls -l /proc/$(pgrep -x Hyprland || pgrep -x labwc || pgrep -x gnome-shell)/fd | grep renderD'`.


### Agent desktops

An agent desktop is a desktop plus an AI agent's desktop app, built on that desktop's
image (target `<desktop>-<agent>`). Each has its own instances and ports, so it can
run beside the distro's plain desktops. Every image also has the
[CLI installers](#cli-installers) for the agents' terminal tools.

| Target | Adds | Desktop & distros | VNC / noVNC (host) | README |
|--------|------|-------------------|--------------------|--------|
| `lxqt-opencode`, `gnome-opencode` | OpenCode Desktop and the `opencode` terminal UI | LXQt (ubuntu, fedora), GNOME Flashback (ubuntu) | 7150+N / 6330+N | [container/opencode](../container/opencode/README.md) |
| `lxqt-antigravity`, `gnome-antigravity` | Google Antigravity App and its Python SDK (`install_cli_agy` for the `agy` CLI) | LXQt (ubuntu, fedora), GNOME Flashback (ubuntu) | 7200+N / 6380+N | [container/antigravity](../container/antigravity/README.md) |
| `gnome-claude` | the Claude desktop app (`claude-desktop`, beta) | GNOME Flashback (ubuntu) | 7400+N / 6580+N | [container/claude](../container/claude/README.md) |
| `lxqt-codex`, `gnome-codex` | ChatGPT desktop app with Codex (preview) | LXQt (ubuntu, fedora), GNOME (ubuntu, debian) | 7500+N / 6630+N | [container/codex](../container/codex/README.md) |
| `gnome-grok` | Cursor editor and xAI Python SDK (`xai-sdk`) (`install_cli_grok` for the Grok Build CLI) | GNOME Flashback (ubuntu) | 7550+N / 6680+N | [container/grok](../container/grok/README.md) |

```bash
d_target=lxqt-opencode d_build                  # builds vnc-desktop-ubuntu:lxqt-2604 first (lxqt-oc also works)
d_select 1; d_target=lxqt-oc d_run              # u26-lxqt-oc-7151
d_distro=fedora d_target=lxqt-oc d_run          # Fedora's: f45-lxqt-oc-7151
d_target=gnome-oc d_run                         # on Ubuntu's GNOME Flashback instead
d_target=lxqt-cx d_run                          # ChatGPT desktop with Codex
```

`d_target` accepts either the full agent name (`opencode`, `antigravity`, `claude`, `codex`, `grok`) or
its short form (`oc`, `agy`, `cl`, `cx`, `grk`), e.g. `gnome-agy` or `gnome-cl`. Image tags always use
the full name (`vnc-desktop-ubuntu:gnome-antigravity-2604`), while instance names use the
short form (`u26-gnome-agy-7201`). Any `<desktop>-<agent>` pair whose desktop exists for
`$d_distro` and whose agent `Containerfile` has a `<distro>` stage using `FROM ${BASE}`
also works (for example `xfce-opencode` or `kde-antigravity` on Ubuntu), even if it isn't
in the curated defaults above.

The ports belong to the agent, not the desktop: `lxqt-opencode` and `gnome-opencode`
on the same N want the same ports, so run them on different numbers.

Codex uses VNC 7500+N and noVNC 6630+N. The desktop app is currently a preview and
includes ChatGPT alongside Codex. OpenAI provides Ubuntu/Debian `.deb` and Fedora `.rpm`
packages for amd64 and arm64; its compatibility page currently lists Fedora 43/44, while
this repository uses Fedora 45. Arch's installer performs a full system upgrade, so
there is no Arch agent stage.

All four agent desktops build on amd64 and arm64. `gnome-claude` is Ubuntu only, as the
app is still in beta; it gives a new home a passwordless keyring for the app's secrets
(not encrypted), see its README.

#### Prebuilt images (GHCR)

The [Release Unified Desktops Image](../.github/workflows/release-desktops-image.yml)
workflow builds and publishes a multi-arch (`amd64` and `arm64`) Ubuntu Unified `desktops`
image (GNOME Flashback + LXQt, with the runtime system dependencies for all `$HOME` agent
and tool installers preinstalled):

- `ghcr.io/edswarthout/vnc-desktop-ubuntu:desktops-2604`

The [Release Images](../.github/workflows/release-images.yml) workflow builds and publishes
multi-arch (`amd64` and `arm64`) Ubuntu GNOME single-agent images to GitHub Container Registry:

- `ghcr.io/edswarthout/vnc-desktop-ubuntu:gnome-antigravity-2604`
- `ghcr.io/edswarthout/vnc-desktop-ubuntu:gnome-claude-2604`
- `ghcr.io/edswarthout/vnc-desktop-ubuntu:gnome-codex-2604`
- `ghcr.io/edswarthout/vnc-desktop-ubuntu:gnome-opencode-2604`

The [Release NVIDIA NGC Images](../.github/workflows/release-nvidia-images.yml) workflow
builds and publishes multi-arch (`amd64` and `arm64`) NVIDIA NGC `gnome-antigravity`
images:

- `ghcr.io/edswarthout/vnc-desktop-nvpt:gnome-antigravity-2611`
- `ghcr.io/edswarthout/vnc-desktop-nvjax:gnome-antigravity-2611`
- `ghcr.io/edswarthout/vnc-desktop-nvcdl:gnome-antigravity-2611`

To pull and tag one locally for `d_run` (falls back with a message telling you a local
`d_build` is required if the target isn't published on `$d_registry`):

```bash
d_target=desktops d_pull
# or single-agent images:
d_target=gnome-antigravity d_pull
d_target=gnome-claude d_pull
d_target=gnome-codex d_pull
d_target=gnome-opencode d_pull
# NVIDIA NGC (with GPU):
d_distro=nvpt d_target=gnome-antigravity d_pull
d_distro=nvjax d_target=gnome-antigravity d_pull
d_distro=nvcdl d_target=gnome-antigravity d_pull
```

Prebuilt images use the Containerfile default user `ed` (`1001:1001`). On a host whose
user has a different UID/GID, either map your user to `1001:1001` via `d_podrun_opts`
(Podman 4.3+, since `env.rc` sets `PODMAN_USERNS=keep-id` after sourcing `.env`; works both
standalone and with `d_pod`) and set `d_user=ed` in `.env` so the home mounts at `/home/ed`:

```bash
d_user=ed
d_podrun_opts=("--userns=keep-id:uid=1001,gid=1001")
```

or build locally with `d_build` for your own UID/GID. Override `d_registry` in `.env` to
pull from a fork. `d_pull` then overlays your checkout's [CLI installers](#cli-installers)
(`d_cli_installers=0` to keep the image's own). To seed new homes from a pulled image with your own dotfiles, set
`d_user_files=1` (or a path) before `d_pull`, or run `d_build_user_files` afterwards
(see [Run an instance](#run-an-instance)).

### Distros

Select one with `d_distro`, per command or in `.env`, together with a target that
distro has (the default, `lxqt`, isn't on Debian or Arch):
```bash
d_distro=debian d_0                      # podman pull docker.io/library/debian:trixie
d_distro=debian d_target=gnome d_build   # vnc-desktop-debian:gnome-13
d_select 5
d_distro=debian d_target=gnome d_run     # d13-gnome-6955, home $d_dir/d13-gnome-6955
```
Each distro's instances have their own names, homes and ports (see [Run an
instance](#run-an-instance)), so instance 5 of every distro can run side by side.
Each has its own package cache, because their packages can share a file name but
not the contents.

**Fedora** (`registry.fedoraproject.org/fedora:45`): dnf keeps its downloads and
metadata in `/var/cache/apt-fedora`, so `apt-cache-fedora` is shared like the apt
caches. Chrome is Google's rpm (x86_64 and aarch64).

**Arch Linux** (rolling, amd64 only): Google Chrome isn't in Arch's repositories,
so `browser` has Chromium, with `--no-sandbox` from `/etc/chromium-flags.conf` and a
`/usr/local/bin/chromium` wrapper that adds `--use-angle=swiftshader` unless running on
GPU-backed Wayland (`hyprland`, or `labwc` with `d_dri_render`). For automation, name the browser:
`d_chrome_bin=chromium d_chrome` (profile `~/.config/chromium-automation`); see
[chrome/README.md](../chrome/README.md). Its package cache holds pacman's packages
(the image's pacman has `CacheDir = /var/cache/apt-archlinux/`). noVNC and
websockify aren't packaged, so they come from noVNC's release tarball and PyPI
(`NOVNC_VERSION`, `WEBSOCKIFY_VERSION` build args); `pasta` is a hard link instead
of Arch's symlink, as a host with AppArmor profiles for passt and pasta (Ubuntu)
otherwise confines it with the wrong one and nested containers get no network.

**NVIDIA NGC** (`container/nvidia/`; Ubuntu 24.04; amd64 and arm64; see the step-by-step
[NVIDIA NGC Getting Started guide](NVIDIA-NGC-Getting-Started.md)): one distro per
NGC image: `nvpt` (`nvcr.io/nvidia/pytorch:26.11-py3`), `nvjax`
(`nvcr.io/nvidia/jax:26.11-py3`), and `nvcdl`
(`nvcr.io/nvidia/cuda-dl-base:26.11-cuda13.5-devel-ubuntu24.04`).
Each builds its `browser` base in one step from `container/nvidia/Containerfile` on
NVIDIA's image (stage `nvidia`: TigerVNC/noVNC, Chrome, Dropbear SSH, user-writable
`/opt/uv` with `uv`, nested rootless podman with Ubuntu 24.04's podman
4.9 and CNI, `vnc-pkg`, and the full shared development toolset: build-essential, git,
graphviz, shellcheck, gh, ripgrep, tmux, …, but no npm), then the distro's own stage:
- `nvpt`: `ffmpeg`, `torchaudio` built against NGC's torch, `torchcodec`, and the latest
  transformers, datasets, diffusers, accelerate, sentence-transformers, Keras 3
  (`KERAS_BACKEND=torch`), visualkeras, netron, librosa and openai, with NGC's torch stack
  and numpy pinned in `/etc/pip/constraint.txt` (`PIP_CONSTRAINT` and `UV_CONSTRAINT` both
  set at runtime so neither `pip install --user` nor `uv pip install` can shadow NGC's CUDA
  stack; NGC's torchtitan then has a newer datasets than it declares).
- `nvjax`: mirrors `nvpt`'s JupyterLab/`jupytext` support plus JAX dev/test packages,
  with NGC's `jax`/`jaxlib`/`numpy` pinned in `/etc/pip/constraint.txt`.
- `nvcdl`: CUDA 13.5 + cuDNN + NCCL + TensorRT (no PyTorch or JAX), mirroring `nvpt`/`nvjax`
  JupyterLab/`jupytext` support plus `nvidia-cudnn-frontend` and `cupy-cuda13x`.

Desktops (`lxqt` via `container/lxqt/`, `gnome` Flashback via `container/gnome/`) and
agent desktops (`lxqt-antigravity`, `gnome-antigravity` via `container/antigravity/`,
whose `/opt/venv` uses `--system-site-packages` and `-c /etc/pip/constraint.txt` when
present) layer on top of `browser` without rebuilding the ML stack. Multi-arch
`gnome-antigravity` images for all three NGC distros are also published to GHCR
(`d_distro=nvpt|nvjax|nvcdl d_target=gnome-agy d_pull`). Images are
`vnc-desktop-nv{pt,jax,cdl}:<target>-2611`, instances `nvpt2611-<desktop>-<7600+N>`,
`nvjax2611-<desktop>-<7650+N>`, `nvcdl2611-<desktop>-<7700+N>` (or `*-<desktop>-agy-<7200+N>`):
the short distro name carries the NGC release, so a new release gets new instances and
homes. They share the `ubuntu` apt cache (their os-release ID; Ubuntu's one pool gives
24.04's and 26.04's .debs different names). `d_run` adds the GPU (`d_gpu`: `auto` passes
`--device nvidia.com/gpu=all` when the host has an NVIDIA CDI spec; `0` never, `1`
always), `/dev/shm` of `d_nvidia_shm_size` (8g), NVIDIA's memlock/stack ulimits, and
Dropbear SSH when `d_ssh=1` (`8600+N` for `nvpt`, `8650+N` for `nvjax`, `8700+N` for
`nvcdl`, `8200+N` for `lxqt-antigravity`). On hosts whose CDI spec adds the host's `render`
GID to the user's groups, `d_run` names that GID `render` in `/etc/group` (`podman exec -u
root … groupadd`; `d_run_cmd` containers keep it unnamed).

Host setup (nvidia-container-toolkit 1.20; amd64 and the arm64 DGX Spark):
`nvidia-cdi-refresh.service` writes the spec to `/run/cdi/nvidia.yaml`, and the default
spec needs two settings in `/etc/nvidia-container-toolkit/nvidia-cdi-refresh.env`:
- `NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification` leaves out the
  hook that mounts a file over `/proc/driver/nvidia/params`. With that mount on `/proc`,
  nested containers in a GPU instance fail with
  ``crun: mount `proc` to `proc`: Operation not permitted``.
- `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes` stops the
  spec from adding the device nodes' group (the host's `render` GID) to the container
  user's supplementary groups. Ubuntu 24.04's podman 4.9 (as on the DGX Spark) needs it:
  its older CDI parser can't resolve a spec with those GIDs, and fails with
  `Error: setting up CDI devices: unresolvable CDI devices nvidia.com/gpu=all` (see
  `TODO.md`).

With both settings, `nvpt` and `nvjax` run on the Spark's GPU. On the host:
```bash
printf '%s\n' \
    NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification \
    NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes |
    sudo tee -a /etc/nvidia-container-toolkit/nvidia-cdi-refresh.env
sudo rm -f /etc/cdi/nvidia.yaml /etc/cdi/nvidia.json   # older specs, still read by podman
sudo systemctl restart nvidia-cdi-refresh.service       # rewrites /run/cdi/nvidia.yaml
podman run --rm --device nvidia.com/gpu=all ubuntu nvidia-smi -L
```
Then restart the instance (`d_run` again). If podman already ran in it, also run
`podman system migrate` there.
```bash
d_distro=nvpt d_build                           # vnc-desktop-nvpt:lxqt-2611
d_distro=nvpt d_target=lxqt-agy d_build         # vnc-desktop-nvpt:lxqt-antigravity-2611
d_select 1
d_distro=nvpt d_ssh=1 d_run                     # nvpt2611-lxqt-7601, VNC 7601, noVNC 6781, SSH 8601
d_distro=nvjax d_target=lxqt-agy d_ssh=1 d_run  # nvjax2611-lxqt-agy-7201, VNC 7201, noVNC 6381, SSH 8201
```

Every distro's `vnc` stage uses the same `vncserver` front end
(`vncserver-wrapper`), as the packaged ones differ (Debian/Ubuntu's is a perl script,
Arch's and Fedora's only work with systemd).

An instance created before a distro's cache directory existed doesn't have it
mounted, so `d_build` for that distro inside it fails until the instance is
recreated with `d_run` from the host (or `d_aptcaches[<distro>]=…` points somewhere
else).

### CLI installers

Every image you `d_build` or `d_pull` has these in `/usr/local/bin`. They are added
by a small overlay layer (`container/cli-installers/Containerfile`), last, before the
[user-files](#run-an-instance) layer, not by the `browser` stage, so editing an
installer rebuilds only that layer (`d_cli_installers=0` turns it off;
`d_build_cli_installers` reapplies it). They are self-contained, so they also run
from anywhere, for example straight from a checkout:
`container/cli-installers/install_cli_claude`. Scripts follow
`install_<type>_<name>` (`app`, `browser`, `cli`, `server`; `desktop` is reserved for
Desktop Environments, and `agy` is used for user-entered Antigravity references). Run
them as yourself (in a terminal on the desktop, or with `d_exec`): each installs into
the home volume, where the tool persists across rebuilds and updates itself (or upgrades
in place on re-run).

| Installer | Installs | Then |
|-----------|----------|------|
| `install_cli_claude` | [Claude Code](https://claude.com/claude-code), `~/.local/bin/claude` | `claude` |
| `install_cli_agy` | the [Antigravity](https://antigravity.google) CLI, `~/.local/bin/agy` | `agy` |
| `install_cli_opencode` | [OpenCode](https://opencode.ai)'s own build, `~/.opencode/bin` (first on PATH via `~/.bashrc`) | `opencode` |
| `install_cli_codex` | [OpenAI Codex CLI](https://github.com/openai/codex), `~/.local/bin/codex` | `codex` |
| `install_cli_grok` | xAI's [Grok Build](https://grok.com/product/build/install.sh) unified CLI (`agent-host`, `grok`, `agent`, `gork`, `cursor-agent` in `~/.local/bin`) | `grok`; `grok update` |

A new home's `~/.bashrc` puts `~/.local/bin` on PATH when it exists, so these work
in the next shell. Notes:
- `install_cli_grok X.Y.Z` installs that version; `GROK_CHANNEL=alpha install_cli_grok`
  the alpha channel. It runs `https://grok.com/product/build/install.sh` (which also
  links `~/.local/bin/cursor-agent` for Cursor's `cursor agent` shim). On first launch
  `grok` opens Chrome to sign in (`grok login --device-auth` without one).

#### `$HOME` GUI app, browser, and server installers

The same overlay also includes architecture-neutral (`amd64` + `arm64`) user-space
installers that unpack GUI apps and browsers into `~/.local/opt/<app>` (without root),
write a container-safe wrapper (`--no-sandbox --password-store=basic`, plus conditional
`--use-angle=swiftshader`) in `~/.local/bin/`, and register a desktop menu entry in
`~/.local/share/applications/` (using `install_app_*` so `desktop` stays reserved for
Desktop Environments), as well as local server installers (`install_server_*`). They
persist across image rebuilds and shared homes (`d_home_name`), add 0 MB to base images,
and accept `--uninstall` where noted (removes binaries/launchers while keeping
`~/.config/`). Re-running upgrades in place.

| Installer | Installs | Launcher |
|-----------|----------|----------|
| `install_app_podman` | [Podman Desktop](https://podman-desktop.io) (`~/.local/opt/podman-desktop`); wrapper points `XDG_RUNTIME_DIR` at `/run/user/<uid>` (tmpfs mounted by `d_run`) so Podman Desktop finds its local Podman socket | `podman-desktop` |
| `install_app_agy` | Google Antigravity App (`~/.local/opt/Antigravity`) + `google-antigravity` Python SDK in `~/.local/opt/agy-venv` via `uv` (`--no-sdk` to skip; respects NGC `/etc/pip/constraint.txt`) | `antigravity` |
| `install_app_opencode` | OpenCode Desktop (`~/.local/opt/OpenCode`) + `~/.local/bin/opencode` CLI symlink (when not already present) | `ai.opencode` |
| `install_app_codex` | ChatGPT / Codex Desktop (`~/.local/opt/chatgpt`; hints `vnc-pkg install bubblewrap` if `bwrap` is absent) | `chatgpt` |
| `install_app_cursor` | Cursor editor (`~/.local/opt/cursor`; pass `--xai-sdk` to also install `xai-sdk` into `~/.local/opt/xai-venv`) | `cursor` |
| `install_app_claude` | Claude Desktop (`~/.local/opt/claude-desktop`, passwordless keyring bootstrap; hints `vnc-pkg install gnome-keyring` if absent) | `claude-desktop` |
| `install_app_tether` | [Open WebUI Tether](https://github.com/open-webui/tether) (`~/.local/opt/tether`, official `.deb`, SHA-256 verified against the GitHub release digest): Open WebUI's desktop companion, which signs in to an Open WebUI server and gives it this desktop's Open Terminal and tools (see [`d_pod`](#run-an-instance)) | `tether` |
| `install_browser_helium` | [Helium](https://helium.computer) browser (`~/.local/opt/helium`, official tarball, SHA-256 verified against the GitHub release digest, GPG when `gpg` exists). Widevine DRM is opt-in through Helium's own prompt the first time a site needs it | `helium` |
| `install_server_openterminal` | [Open Terminal](https://github.com/open-webui/open-terminal), Open WebUI's terminal server, bare metal in this desktop (`uv tool install`): commands, files and, in host desktop mode, screenshots, mouse and keyboard on this X11 desktop, for an Open WebUI server that adds it as a machine. Writes `~/.config/open-terminal/config.toml` (mode 600: a generated API key; `127.0.0.1:8001`) and the launcher `open-terminal-desktop` (`--start`, `--stop`, `--key`); `--autostart` starts it with the session; `--no-desktop` leaves only the API (shell, files, git: no desktop tools or Chrome tab), also in an existing config. The desktop tools need tkinter (`vnc-pkg install python3-tk`) | `open-terminal-desktop` |
| `install_server_t3code` | [T3 Code](https://t3.codes) — categorized under `server` because `t3` runs a local web GUI server (`http://127.0.0.1:3773`) controlling coding-agent CLIs on PATH (such as `install_cli_claude`). Unpacks a release in `~/.t3/runtime/versions/<v>` (~500 MB) and `~/.local/bin/t3`. Set `T3CODE_VERSION=X.Y.Z` or `T3CODE_CHANNEL=nightly`; open the printed pairing URL in Chrome in the instance (`t3 up` and `t3 service` need a systemd user session, which the instance doesn't have) | `t3`; `t3 update` |

## Run an instance

Instances are numbered 1-49, separately per distro. The number picks the ports; the
name comes from the image tag and the VNC port (below). The agent desktops and
`devtools` have ports of their own, so they can run beside the distro's desktops; the
same agent on two distros shares its ports. Nested instances, run inside an
instance, are named differently; see item 4 of "Inside the container".

An instance is named `<short_distro>-<short_target>-<VNC port>` (`u26`, `d13`, `f45`,
`arch`, `nvpt2611`, `nvjax2611`, `nvcdl2611`, with agents abbreviated `oc`/`agy`/`cl`/`cx`/`grk`). Its container, hostname and home
(under `$d_dir`) all have that name.

| Distro / target | Instance N, e.g. | VNC port (host) | noVNC port (host) |
|-----------------|------------------|-----------------|-------------------|
| ubuntu          | `u26-lxqt-<6900+N>` | 6900+N | 6080+N |
| debian          | `d13-gnome-<6950+N>`  | 6950+N | 6130+N |
| archlinux       | `arch-openbox-<7050+N>` | 7050+N | 6230+N |
| fedora          | `f45-lxqt-<7350+N>`   | 7350+N | 6530+N |
| nvpt            | `nvpt2611-lxqt-<7600+N>` | 7600+N | 6780+N |
| nvjax           | `nvjax2611-lxqt-<7650+N>` | 7650+N | 6830+N |
| nvcdl           | `nvcdl2611-lxqt-<7700+N>` | 7700+N | 6730+N |
| `devtools`      | `u26-devtools-<7000+N>` | 7000+N | 6180+N |
| `*-opencode` / `*-oc`    | `u26-lxqt-oc-<7150+N>` | 7150+N | 6330+N |
| `*-antigravity` / `*-agy` | `f45-lxqt-agy-<7200+N>` | 7200+N | 6380+N |
| `*-claude` / `*-cl`      | `u26-gnome-cl-<7400+N>` | 7400+N | 6580+N |
| `*-codex` / `*-cx`      | `u26-lxqt-cx-<7500+N>` | 7500+N | 6630+N |
| `*-grok` / `*-grk`      | `u26-gnome-grk-<7550+N>` | 7550+N | 6680+N |

`gnomewl` also has RDP on 7450+N, published only with `d_rdp=1` ([Wayland desktops](#wayland-desktops)).

**SSH:** every image, on every distro (from the headless `base` up: the desktops, agent
desktops and `devtools` too), runs an SSH server, [Dropbear](https://matt.ucc.asn.au/dropbear/dropbear.html),
as the container user on port 2222. With `d_ssh=1` (in `.env` or per command) `d_run`
publishes it on **the VNC port + 1000** (`d_ssh_offset`), respecting `d_bind`:
`u26-lxqt-6901` → 7901, `u26-lxqt-oc-7151` → 8151, `d13-gnome-6951` → 7951,
`f45-lxqt-7351` → 8351, `arch-openbox-7051` → 8051. Login is by
key only (passwords and root are refused): `d_ssh_enroll` adds the public key of the
first identity ssh would offer (your `~/.ssh/config` `IdentityFile`, else `~/.ssh/id_*`;
or a key or file you pass) to the home's `~/.ssh/authorized_keys` and forgets the
instance's old host key in your `known_hosts` (as `127.0.0.1` and as this host's name);
`d_ssh` logs in. Both say so when the instance doesn't publish SSH (started without
`d_ssh=1`: "Connection refused"); `d_ssh=1 d_run` fixes it and keeps the home. The SSH
server refuses keys when the home or `~/.ssh` is writable by group or others ("Permission
denied (publickey)"; `d_logs` shows "must be owned by user or root, and not writable by
group or others"), as a home made with umask 002 is, e.g. on NFS: `d_ssh_enroll` removes
that permission (`chmod go-w`) and says so. Sessions get the container's
environment, as `d_exec` does. The host key is made in the home on first boot
(`~/.config/vnc-desktop/sshd/`), so it survives rebuilds; a new home gets a new one. SFTP
and `scp` (also `scp -O`) work. From another machine: `ssh -p <VNC port + 1000> <user>@<host>`.

```bash
d_select 1; d_ssh=1 d_run; d_ssh_enroll; d_ssh   # u26-lxqt-6901: SSH on 7901
```

So Ubuntu's `lxqt`, instance 1, is `u26-lxqt-6901`, VNC 6901,
noVNC 6081. Every target has its own instance and home, but the ports are per distro
(or per `devtools`/agent row): `xfce` and `lxqt` on the same N want the same ports
(their names end alike), so run them on different numbers. `d_run_new` skips numbers
whose VNC port another container or home already ends in.

`d_select N` only picks the number: the name, home and ports follow
`d_distro` and `d_target` at the time of each command, so after `d_select 1`,
`d_distro=debian d_target=gnome d_run` runs `d13-gnome-6951`, and
`d_target=lxqt-oc d_vnc` (or `d_target=lxqt-opencode d_vnc`) connects to `u26-lxqt-oc-7151`.
`d_select N` also works in `.env`, so every shell that sources `env.rc` starts with that
instance selected (e.g. `d_target=desktops` and `d_select 5`).

```bash
d_select 1     # or d_run_new: the next number with no container and no home dir yet
d_run          # creates the home dir and starts (or replaces) the container
```

The VNC password never goes into the container's environment (where it would
show in `podman inspect` and be inherited by everything on the desktop). While
the home has no `~/.config/tigervnc/passwd`, `d_run` writes `$VNC_PASSWORD` to
`passwd.init` next to it (mode 600) and refuses to start without one (the
headless `base` stage needs no password); on first start `start.sh` turns that
into `passwd` and deletes it. After that the stored password is used. Inside an
instance, a nested instance copies this instance's `passwd` instead when
`$VNC_PASSWORD` isn't set. `start.sh` also writes an `xstartup` that runs the
image's session, unless the home has one (a customised one is kept).

`d_run` uses `--replace`, so running it again restarts the instance from the
current image; the home dir is kept.

**Sharing one home across desktops, distros, and agent desktops (`d_home_name`,
`d_home_dir`):** by default each `(distro, target, N)` has its own home directory. Since
`xstartup` delegates to the image's `/usr/local/bin/vnc-session`, one home works across
desktops, distros, and agent desktops:
- `d_home_name=work` (in `.env` or per command) mounts `<homes dir>/home-work` (nested:
  `~/Containers/home-work`) instead of `<homes dir>/<instance name>`.
- `d_home_dir=/path/to/home` mounts an explicit host path (overriding `d_home_name` — for
  example `$d_dir/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901` to run a nested
  instance's home directly on the host).
- **Strictly sequential:** only one running container may use a given home at a time
  (checked via both `podman` mounts and an active kernel `flock` on
  `~/.config/vnc-desktop/.home.lock`, including across host and nested containers). Stop
  the running container before starting another on the same home, so Chrome and Electron
  agent profiles never collide.
- Switching an X11-initialized home to `labwc`/`hyprland` or `gnomewl` makes `d_run`
  pass `$VNC_PASSWORD` in again: `start.sh` then rewrites `passwd`, `passwd.plain` and
  `rdp-pass` together, so X11, Wayland and RDP logins of the home always match.
- NVIDIA NGC images (Podman 4 / CNI) keep their nested container storage at
  `~/.local/share/containers/storage-cni` so sharing a home with Podman 5 distros
  (`netavark`) never clashes. Nested images an NGC home pulled before this change stay in
  `~/.local/share/containers/storage` but are no longer listed (pull them again, or delete
  that directory with `podman unshare rm -rf` to reclaim the space).
- Shared homes live in each distro's homes dir (`d_homes0[<distro>]`, default `$d_dir`):
  `d_home_name=work` is one home across distros only while no distro has its own
  `d_homes0` entry (otherwise use `d_home_dir`).
- `d_rm` keeps a shared or custom home by default; pass `d_rm --rm-home` to delete it
  (refused while any other container still mounts it). `d_test` and `d_screenshots` always
  use a fresh throwaway home even when `d_home_name` or `d_home_dir` is set in `.env`.

**Running in a pod (`d_pod`):** `d_pod=NAME d_run` starts the instance in the podman pod
`NAME`, creating it first if it doesn't exist (`container/pod/env.rc`). The pod's containers
share one network namespace, so the desktop and services in the pod (a model server,
[Open WebUI](https://github.com/open-webui/open-webui), a database, …) reach each other on
`localhost`, and `podman pod stop|start|rm` acts on all of them:

```bash
d_select 1
d_pod_ports=(3000:8080)        # extra ports for the pod's other containers (on d_bind)
d_ssh=1 d_pod=webui d_run      # creates pod webui: VNC 6901, noVNC 6081, SSH 7901, 3000
podman run -d --pod webui --name web ghcr.io/open-webui/open-webui:main   # :8080 in the pod
d_novnc                        # Chrome in the desktop: http://localhost:8080
d_pod_ls; d_pod_rm webui       # list; remove the pod and its containers (homes kept)
```

- A pod's published ports are fixed when it is created. So the pod gets them all at once:
  the instance's VNC, noVNC, RDP (`d_rdp=1`) and SSH (`d_ssh=1`) ports on `d_bind`, plus
  `d_pod_ports` (`[HOST:]PORT`, or `IP:HOST:PORT`). Set `d_pod_ports` in `.env` or as a
  statement of its own: bash takes no array as a per-command prefix.
- `d_run` on an existing pod (another project created it, or `d_run` again later) checks
  that the pod publishes the instance's ports and holds no other desktop (one desktop
  per pod, as both would listen on 5901, 6080 and 2222). `d_pod_create [N]` creates the
  pod for instance N without starting the desktop, for a project that starts its own
  containers in the pod first.
- The pod shares only the network (`d_pod_share=net`), so each container keeps its own
  hostname and IPC. It also carries what belongs on the pod rather than a member container:
  the user namespace (`--userns=keep-id`, unless overridden in `d_podrun_opts`), the
  `/dev/shm` size (the instance's, e.g. 2g, or NVIDIA's `d_nvidia_shm_size`), and
  `d_podrun_opts` (flags that go to `podman pod create` with `d_pod` or `podman run`
  standalone, such as `--network=pasta:-T,5201,--map-gw`, extra `-p` mappings, `--dns`,
  `--add-host`, or `--userns=...`). Keep `d_run_opts` strictly to container-level options
  that don't conflict with `--pod` (`-v`, `-e`, `--device`, `--cap-add`, resource limits);
  `d_pod` refuses pod-conflicting flags in `d_run_opts`.
- `d_rm` removes the instance and leaves its pod. `d_run_cmd`, `d_test` and `d_screenshots`
  ignore `d_pod`.
- Inside the desktop, `install_app_tether` installs
  [Open WebUI Tether](https://github.com/open-webui/tether), which gives an Open WebUI
  server this desktop's terminal and tools (sign in to `http://localhost:8080`).
  `install_server_openterminal` does the same without an app: Open Terminal as a server on
  `127.0.0.1:8001`, which Open WebUI in the pod adds as a machine
  (`http://localhost:8001`, key from `open-terminal-desktop --key`).
  The separate `webuipod` project runs Open WebUI and Open Terminal in
  such a pod.

**Your own files in new homes (`d_build_user_files`):** put dotfiles or assets in
`user_files/common/` (shared across distros) and/or `user_files/<distro>/` (`ubuntu/`,
`debian/`, `fedora/`, `archlinux/`; gitignored; distro files override `common/`), laid
out as in the home (e.g. `.bashrc`, `.bash_aliases`, `Downloads/…`). Run
`d_build_user_files` on any built or `d_pull`'d GHCR image to overlay
`/usr/local/share/user_files.tar` in a ~1-second generic stage without rebuilding `base`
or any desktop layer (preserving the image's user, e.g. `ed` on GHCR images). On a new
home's first boot, `start.sh` unpacks `/usr/local/share/user_files.tar` over `/etc/skel`.
Existing homes are not touched, and later edits in the home are kept.

- Set `d_user_files=1` (in `.env` or per command) to run `d_build_user_files`
  automatically after `d_pull` and after top-level `d_build` (intermediate parent stages
  stay clean and cacheable).
- Alternative sources (directory or `.tar`/`.tar.gz`/`.tar.xz`/`.tar.zst` archive):
  - `d_user_files=/path/to/dir-or-archive` (e.g. a shared NFS directory or `~/dotfiles`;
    if a directory contains `common/` or `<distro>/`, those are layered; otherwise the
    directory is packed directly)
  - `d_user_files_dirs[<distro>]=/path/to/dir-or-archive` for per-distro overrides
  - `d_build_user_files /path/to/dir-or-archive` for a one-off source

They are in the image, so leave out secrets if you share it. A `.bashrc` of your
own should keep `start.sh`'s additions (the `~/.local/bin` PATH lines, and the
`D_NAME` prompt lines for nested instances): copy them from a home it set up.

Instances use the host's timezone (`--tz=local`); a nested one gets its parent
instance's.

The container stops if the VNC server or websockify exits — including when you
**Log Out** of the desktop (or exit the `xterm` in `vnc`/`browser`; for Ubuntu's `gnome` see [Desktops](#desktops); `labwc` and `gnomewl`: [Wayland desktops](#wayland-desktops)). `podman start <name>` brings it back; `podman logs <name>` shows
which one exited.

## Connect to the desktop

- **Browser (noVNC):** `d_novnc` opens the selected instance's local page
  (`http://127.0.0.1:<port>/vnc.html`, which browsers treat as a secure context) in your
  default browser (`xdg-open`), and prints the remote URL for other machines:
  `https://<host>:6081/vnc.html` for Ubuntu instance 1 (see the table above). Set
  `d_novnc_params='resize=remote'` in `.env` (or per command) to append query options
  (`password=` is refused so secrets never leak into URLs or browser history). Clicking
  noVNC's **Fullscreen** button in a Chromium-based browser over a secure context
  (`127.0.0.1` or `https://`) activates the Keyboard Lock API (`app/kbd-lock.js`) so
  system chords (`Alt+Tab`, `Super+Space`, `Ctrl+W`) pass straight to the desktop (hold
  `Esc` to exit fullscreen; Firefox doesn't support Keyboard Lock — in Firefox or a
  normal tab, use noVNC's left sidebar **Extra Keys**). Then
  enter the VNC password. The port serves both HTTP and HTTPS. Use HTTPS from other
  machines: browsers give noVNC the Web Crypto API only over HTTPS or on `localhost`/`127.0.0.1`,
  and `labwc`'s and `hyprland`'s login needs it ("Cannot read properties of undefined (reading
  'importKey')" over plain HTTP). Each instance makes a **self-signed certificate** on
  first boot (`~/.config/vnc-desktop/novnc-self.{crt,key}`), so the browser warns once
  per instance, and Chrome probably won't offer to save the password on a page with a
  certificate error. To avoid both, give it a certificate your browser trusts: see
  [Trusted noVNC certificate](#trusted-novnc-certificate-mkcert).
- **VNC client:** `d_vnc` runs `vncviewer` against the selected instance using
  its stored password file (`FullscreenSystemKeys=1` is on by default in TigerVNC so
  fullscreen passes `Alt+Tab` and `Super` chords straight to the desktop; images ship
  TigerVNC 1.16.2+, where **`Ctrl+Alt+G`** grabs the keyboard in windowed mode and
  **`Ctrl+Alt`** releases it; nested `d_vnc` automatically sets
  `-ShortcutModifiers=Ctrl,Shift,Alt` on TigerVNC 1.16+ so nested shortcuts don't collide
  with an outer viewer's `Ctrl+Alt`, or `-MenuKey=F9` on TigerVNC ≤1.15; override viewer
  flags with `d_vnc_opts=(...)`). From another machine, point a VNC client at
  `<host>:6901` (Ubuntu instance 1).
- `labwc` and `hyprland` ask for a user name too (the container user), and `gnomewl` can
  also be reached over RDP (`d_rdp=1 d_run`, then `d_rdp`): see
  [Wayland desktops](#wayland-desktops).

> The ports are published on all interfaces and VNC traffic (and noVNC over plain
> HTTP) is unencrypted. Use this only on a trusted LAN behind a firewall, or set
> `d_bind=127.0.0.1` in `.env` and use an SSH tunnel.

### Trusted noVNC certificate (mkcert)

The self-signed certificate names the instance (`u26-labwc-6903`), not the host you
browse to, so trusting it doesn't help. Instead, make one certificate for the host's
names with [mkcert](https://github.com/FiloSottile/mkcert) (a local CA that your
browser trusts) and let every instance on that host use it:

1. On the machine where the browser runs, **as the user who runs the browser** (not
   root: mkcert keeps the CA in the user's home and adds it to that user's Chrome and
   Firefox databases, `~/.pki/nssdb` for Chrome on Linux):
   ```bash
   sudo apt install mkcert libnss3-tools     # libnss3-tools: certutil
   ls ~/.pki/nssdb || { mkdir -p ~/.pki/nssdb && certutil -d sql:$HOME/.pki/nssdb -N --empty-password; }
   mkcert -install    # system trust store (asks for sudo) and the browsers' databases
   ```
   (`~/.pki/nssdb` only needs creating if Chrome has never run as that user.)
2. Still there, make a certificate for every name you reach the instance host by, and
   copy both files to that host (keep the key mode 600):
   ```bash
   mkcert myhost myhost.lan localhost 127.0.0.1   # → myhost+3.pem, myhost+3-key.pem
   ```
3. On the instance host, in `.env`:
   ```bash
   d_novnc_cert=$HOME/.config/vnc-desktop-certs/myhost+3.pem
   d_novnc_key=$HOME/.config/vnc-desktop-certs/myhost+3-key.pem
   ```
   then `source env.rc` and `d_run`: it copies them into each instance's home as
   `~/.config/vnc-desktop/novnc.{crt,key}` (mode 600) on every run, and `start.sh` uses
   them instead of the self-signed one.
4. Restart the browser completely; `https://myhost:6081/vnc.html` shows as secure (and
   the browser can offer to save the password).

A browser on another machine needs the CA too: copy `rootCA.pem` from `mkcert -CAROOT`
(never `rootCA-key.pem`, which can sign certificates your browser trusts) and run
`certutil -d sql:$HOME/.pki/nssdb -A -t C,, -n mkcert -i rootCA.pem` there (or import it
in the browser's certificate settings as a trusted authority), then restart the
browser. If `mkcert -install` says "no Firefox and/or Chrome/Chromium security databases
found", it ran as the wrong user (e.g. root: undo with `mkcert -uninstall` there) or
`~/.pki/nssdb` doesn't exist yet (the Chromium snap uses
`~/snap/chromium/current/.pki/nssdb`). mkcert certificates last about two years: make a
new one and `d_run` again. To go back to the self-signed certificate, unset
`d_novnc_cert`/`d_novnc_key` and delete `~/.config/vnc-desktop/novnc.{crt,key}` in the home.

## Inside the container

1. **Install Claude Code** (once per instance; it lives in the home dir and
   updates itself):
   ```bash
   install_cli_claude     # native installer → ~/.local/bin/claude
   claude
   ```
   A new home's `~/.bashrc` puts `~/.local/bin` on PATH when it exists, so tools that
   install there work in the next shell. The other agents' CLIs install the same way
   (see [CLI installers](#cli-installers)).

2. **Set your git identity** (once per instance):
   ```bash
   git config --global user.name  "Your Name"
   git config --global user.email "you@example.com"
   ```

3. **Chrome** (`browser` and up) is in the menu and is the default web
   browser (on Ubuntu and Debian: XFCE's and `xdg-open`'s). It's wrapped to run with `--no-sandbox`
   (needed in the container) and `--use-angle=swiftshader` (keeps WebGL 2 and GPU compositing
   active via Chrome's bundled SwiftShader Vulkan ICD without Xvnc GLX/EGL vsync errors;
   skipped on GPU-backed Wayland or when an explicit `--use-angle`/`--use-gl`/`--disable-gpu`
   flag is given), which is why Chrome shows an "unsupported
   command-line flag" bar.

   **First-launch keyring prompt (GNOME desktops):** on `gnome` and `gnome-*`
   images (except `gnome-claude` and `gnomewl`, which pre-seed a passwordless
   keyring), Chrome's first launch in a new home pops up **"Choose password for
   new keyring"**.
   - **Set a password** to encrypt Chrome's saved passwords, cookies, and
     autofill data on disk (`gnome-keyring` stores Chrome's encryption key in
     an encrypted `~/.local/share/keyrings/Default_keyring.keyring`). Because
     the container has no PAM login, you will be prompted to unlock the keyring
     once per container session after a restart.
   - **Leave it blank and click Continue** (confirming unencrypted storage) to
     avoid future unlock prompts; Chrome's key is then stored in plaintext in
     `~/.local/share/keyrings/`, protected only by the home directory's host
     permissions.
   - **Click Cancel** to skip creating a keyring (Chrome falls back to
     unencrypted basic storage and prompts again next launch).
   - Use **Passwords and Keys** (`seahorse`) on GNOME desktops to inspect,
     change the password of, or delete the keyring later. Desktops without
     `gnome-keyring` (LXQt, XFCE, Openbox, `labwc`) do not prompt and use
     Chrome's basic storage.

4. **Containers inside an instance** (every stage): rootless `podman run`,
   `podman build` etc. work inside the instance. This is a separate podman, not
   the host's: its images and containers live in `~/.local/share/containers`
   in this instance's home dir, it can't see the host's images, and ports it
   publishes are reachable only from inside the instance.

   **Testing a change in a nested desktop.** `env.rc` works inside an instance
   too, so you (or Claude Code running there) can build this image and run it
   as a desktop inside the desktop, without touching the host's instances:
   ```bash
   cd <your clone of this repo>
   source ./env.rc
   d_target=gnome d_build     # build the target you changed (takes minutes)
   d_run_new                  # pick a free instance number; prints its name
   d_target=gnome d_run       # start it with a new home
   d_vnc                      # look at it (or tests/screenshot.sh, item 5)
   ```
   Inside instance `u26-lxqt-6903`, nested instance N prefixes the parent's VNC port:
   `<parent port>-<its usual name>`
   (`6903-u26-gnome-6901`, `6903-d13-gnome-6951`; two levels deep: `6903-6901-u26-lxqt-6902`)
   and its home is `~/Containers/<that name>`,
   a plain directory you can read and copy files into.
   It shows that name in its VNC title and shell prompt, though `hostname`
   still says `u26-lxqt-6903`. It uses the same VNC password as this instance. To check
   that nested podman itself works, run `tests/tests.sh` (ok/FAIL per check).
   Remove a nested instance when you're done:
   ```bash
   d_rm -f 1                  # = podman rm -f + podman unshare rm -rf of its home
   ```
   **Pulling/pushing nested images & remote Podman socket (`container/nested-mix/`):**
   from the host, `d_img_list_in`, `d_img_pull_from`, and `d_img_push_to` stream OCI
   archives (`podman save | podman load`) across the container boundary without temporary
   files or SSH (working on running instances, stopped instances, or raw home paths; pass
   `@` for the selected instance). Inside every image (from `base` up),
   `/usr/local/bin/vnc-podman-sock` starts a rootless Podman REST API socket on
   `${XDG_RUNTIME_DIR:-/tmp/runtime-<uid>}/podman/podman.sock` without systemd, and
   `d_podman_remote` (on an instance with `d_ssh=1` + `d_ssh_enroll`) registers it via
   `podman system connection add` for Host **Podman Desktop** or `podman --connection`:
   ```bash
   d_img_list_in u26-lxqt-6903
   d_img_pull_from u26-lxqt-6903 vnc-desktop-ubuntu:gnome-2604
   d_target=browser d_img_push_to u26-lxqt-6903
   d_select 3; d_ssh=1 d_run; d_ssh_enroll; d_podman_remote   # podman --connection u26-lxqt-6903 ps
   ```
   With `d_ssh=1` the instance starts the socket at every boot, so the connection survives
   restarts (`d_podman_sock=0`: on demand only; then run `d_podman_remote` again after a
   restart). See [container/nested-mix/README.md](../container/nested-mix/README.md).
   Nested instances count against this instance's limit on processes and
   threads (`d_pids_limit` in `env.rc`, 16384; `cat /sys/fs/cgroup/pids.max`
   shows it); podman's default, 2048, is too few for several nested desktops
   ("Resource temporarily unavailable"). The limit is set when the instance is
   created, from the host.
   `podman unshare rm -rf` is needed on the host to delete an instance's
   `.local/share/containers` (see [FAQ](FAQ.md)). How the nesting is set up is described in `AGENTS.md`.

5. **Screenshots** (any desktop stage): `tests/screenshot.sh [FILE.png]` saves a
   full-screen PNG of the desktop and prints its path (the tool depends on the
   desktop; `d_screenshots` installs `scrot` where none is included).

**No general root inside.** The container user has no general `sudo`; sudoers allows
only the boot-time `nested-subids` and `/usr/local/sbin/vnc-pkg` (invoked as `vnc-pkg`).
To install, remove, or upgrade repository packages from inside the instance (using the
shared package cache and cleaning package metadata afterwards):
```bash
vnc-pkg install htop           # apt (Ubuntu/Debian), dnf (Fedora), or pacman (Arch)
vnc-pkg remove htop
vnc-pkg upgrade
```
`vnc-pkg` only accepts repository package names (no flags, local files, or URLs). Changes
live in the container's writable layer and are lost if the container is replaced with
`d_run`, unless you commit the container on the host or add the package to the
`Containerfile` and rebuild. After each change, `vnc-pkg` logs to
`~/.config/vnc-desktop/pkg.log` and writes `~/.config/vnc-desktop/commit-requested` in the
shared home directory so the host can commit the updated image:
```bash
# On the host (or parent instance):
d_commit                       # commit the selected instance to its own tag ($d_commit_image)
d_commit :lxqt-custom          # or snapshot to another tag (d_run doesn't use that one)
d_commit_watch                 # optional: auto-commit whenever commit-requested appears
d_uncommit                     # untag the instance's committed image: d_run starts the built one
```
The default tag is the instance's own, `<image>:<tag>-<VNC port>` (e.g.
`vnc-desktop-ubuntu:lxqt-2604-6901`), and `d_run` starts it instead of the built image when
it exists. The built image is never changed, so other instances of the target, a
`d_build`, and desktops or agent desktops built on it don't see the packages. A rebuild
doesn't reach a committed image either: `d_run` warns when the built image is newer, and
`d_uncommit` goes back to it. `d_rm` removes the committed image with the instance.
For permanent images, fold the packages from `~/.config/vnc-desktop/pkg.log` into
`container/<distro>/Containerfile` (`container/deb/Containerfile` for Ubuntu/Debian) and
rebuild with `d_build`. Per-user tools need no root at all: `pip` in a
`python3 -m venv`, `npm install` in a project or with `--prefix ~/.local`,
and containers in the nested podman.

## Day-to-day

In a new shell, `source env.rc` and `d_select N` before using `d_run`/`d_vnc`/`d_novnc`
(they refuse to run with no instance selected).

```bash
podman ps                          # running instances
d_logs                             # follow selected instance logs (or: podman logs u26-lxqt-6901)
podman stop u26-lxqt-6901          # stop
podman start u26-lxqt-6901         # start again (same container)
podman exec -it u26-lxqt-6901 bash # shell without the desktop
```

**Change the VNC password:** delete `<home>/.config/tigervnc/passwd` on
the host (plus `<home>/.config/tigervnc/passwd.plain` on `labwc`/`hyprland` and
`<home>/.config/vnc-desktop/rdp-pass` on `gnomewl`), update `.env`, `source env.rc`,
then `d_run` again. On X11 desktops only, you can also run `vncpasswd` inside the
container and restart it (that does not update `passwd.plain` or `rdp-pass`).

**Try every target at once:** `d_all N` builds each target of `$d_distro` (Ubuntu: `base vnc browser
xfce lxqt gnome kde mate cinnamon labwc gnomewl devtools lxqt-opencode lxqt-antigravity
gnome-opencode gnome-antigravity gnome-claude lxqt-codex gnome-codex`) and runs it
on instance N, N+1, …, opening a `d_vnc` viewer in the background for each one with a desktop (log
in `/tmp/d_all-<name>.log`). `d_all 11 xfce lxqt` limits it to those targets. N is required, because
`d_run` replaces whatever instance has that number.
What runs once each desktop is up is `$d_all_cmd` (default `d_vnc`): set it in
`.env` or per command to any shell command, which runs with that instance
selected (`$d_name`, `$d_home`, `$d_target`), or to empty for nothing:
```bash
d_all_cmd=d_novnc d_all 11 xfce lxqt                  # browser instead
d_all_cmd='podman logs "$d_name"' d_all 11 gnome      # save each boot log
d_all_cmd= d_all 11                                   # just build and run
```

**Retake the screenshots in `docs/`:** `d_screenshots N [TARGET...]` builds each
desktop, runs it on a new home as instance N (which must be unused; it is
removed again afterwards) and saves `docs/<distro>/<target>.png`.

**Test a target:** `d_test N [TARGET...]` builds each target (default: all of
`$d_distro`), runs it on a new home as instance N (which must be unused; it is
removed again afterwards, unless `d_test_keep=1`) and prints `ok`/`FAIL` per check:
the instance comes up, nested podman works (`tests/tests.sh`), no `VNC_PASSWORD` in
`podman inspect` or any process, no `sudo`, the apt cache mounts, noVNC answers on
IPv4 and IPv6 and over HTTPS, the VNC server survives an RFB client handshake (including
Apple DH where offered), pointer moves reach wayvnc clients (`tests/wayvnc_pointer.sh` on
`labwc`/`hyprland`), the compositor opens the GPU render node when `d_dri_render` is set,
Chrome (on Arch: Chromium) renders a page, a screenshot, the screen can't be locked
(`tests/lock.sh`: it sends every lock request it knows, then checks that typing still
reaches a window), ending the session stops the container and `podman start` brings it
back. Build logs, check output and screenshots go to `$d_test_dir` (default `/tmp/d_test`).
```bash
d_test 20 gnome                    # Ubuntu's gnome on throwaway instance 20
d_distro=debian d_test 20          # every Debian target
d_distro=fedora d_test 20 lxqt     # Fedora's LXQt
```

**Run a program in an instance:** `d_exec COMMAND...` is `podman exec` in the
selected instance without the ambient capabilities `--cap-add` would give it (GTK
programs fail to load icons with them); `d_exec -s` adds the desktop session's
D-Bus environment, and `-d` detaches: `d_exec -s -d gnome-terminal`.
`d_run_cmd [COMMAND...]` (default `bash`) runs a command interactively in a
throwaway container (`--rm`, named `<instance>-cmd`) of the selected instance's image
and home, alongside the instance if it is running (no published ports). It skips
`start.sh`: a new home isn't set up and there is no VNC.

**Automate Chrome in an instance:** `d_chrome [URL...]` starts Chrome on the
selected instance's desktop with its DevTools (remote debugging) port open, inside
the instance only, and `d_chrome_mcp` prints the command that lets Claude Code drive
that browser; `d_devtools` is Chrome DevTools from the shell (`d_devtools list_pages`).
`d_target=devtools` is an image for this: Ubuntu's `gnome` (GNOME Flashback) plus Chrome Canary,
Puppeteer, Playwright (Node and Python, with `uv`), their MCP servers and Lighthouse
(instances `u26-devtools-<7000+N>`, VNC 7000+N, noVNC 6180+N). See [chrome/README.md](../chrome/README.md)
for all of it and the other options.

**Agent desktops:** `d_target=lxqt-opencode d_build`, then `d_select N;
d_target=lxqt-opencode d_run` gives LXQt with OpenCode Desktop in the menu
(Development) and `opencode` (the terminal UI) on the PATH. The others are
`lxqt-antigravity`, `gnome-opencode`, `gnome-antigravity`, `gnome-claude`, `lxqt-codex`
and `gnome-codex`; see
[Agent desktops](#agent-desktops).

**Remove an instance:** `d_rm [N]` removes the container (and its `d_commit` image, if any) **and deletes its per-instance home
directory** (it asks first; `d_rm -f` doesn't). If the instance uses a shared or custom home (`d_home_name` or `d_home_dir`), `d_rm` keeps the home unless `--rm-home` is passed (and no other container still mounts it). Default: the selected instance.

**Rebuild after editing the Containerfile:** `d_build`, then `d_select N` and
`d_run` for each instance. Home dirs are untouched. Changing a distro's `base`
rebuilds everything on it; a desktop's `Containerfile` only that desktop and its
agent desktops.

**Pick up package/Chrome updates:** `d_build` reuses cached layers, so it won't
re-run the package upgrade or re-download Chrome unless the Containerfile changed.
`d_build_fresh` pulls a newer base image if there is one and rebuilds every layer
(`--pull=newer --no-cache`); then `d_run` each instance. Both pass extra
arguments through to `podman build`, and end with a summary: the time taken and,
per package step that ran, how much was downloaded of what it needed (`0 B/105 MB`:
all of it came from the shared cache; apt, dnf and pacman each report it their own way). Each image gets a short
`org.opencontainers.image.description` label (`podman image inspect`), from
`d_descs` in `env.rc`; `d_description="…" d_build` sets your own.

## Quick reference

### Helper commands (`env.rc` and `chrome/env.rc`)

| Command | What it does |
|---------|--------------|
| `d_0` | Pull the base distro image for `$d_distro` |
| `d_pull [OPTS...]` | Pull prebuilt `$d_distro`/`$d_target` from `$d_registry` and tag it locally |
| `d_build [OPTS...]` | Build `$d_target` (and any parent layers it depends on) for `$d_distro` |
| `d_build_fresh [OPTS...]` | `d_build --pull=newer --no-cache` (refresh base image, packages, and Chrome) |
| `d_build_cli_installers [OPTS...]` | Overlay the `install_*` scripts onto the current built or pulled image (automatic after `d_pull`/`d_build`) |
| `d_build_user_files [SOURCE] [OPTS...]` | Overlay `/usr/local/share/user_files.tar` onto the current built or pulled image |
| `d_select N` | Select instance number `N` (`1..49`) |
| `d_info [N]` | Show current distro/target/image, paths, options, ports, status, and `$d_home` (or `$d_home/$d_info_dir`) listing |
| `d_run_new` | Select the next unused instance number for `$d_distro`/`$d_target` |
| `d_run` | Create/replace and start the selected instance (`--replace`, keeps home) |
| `d_run_cmd [CMD...]` | Run `CMD` (default `bash`) interactively in a throwaway container on the selected home |
| `d_vnc` | Open TigerVNC `vncviewer` against the selected instance |
| `d_novnc` | Open noVNC in the local browser and print the remote HTTPS URL |
| `d_rdp` | Connect `xfreerdp3` to `gnomewl`'s RDP port (`d_rdp=1 d_run`) |
| `d_ssh_enroll [KEY\|FILE]` | Authorize the key ssh would offer (`~/.ssh/config` `IdentityFile`, else `~/.ssh/id_*`; or `KEY`/`FILE`) in an instance; forget its old host key |
| `d_ssh [ARGS...]` | `ssh` into the selected instance (`d_ssh=1 d_run`), port VNC + 1000 |
| `d_logs` | Follow `podman logs -f` for the selected instance |
| `d_exec [-s] [-d\|-i\|-t\|-it] [-u USER] CMD...` | Run `CMD` in the selected instance without ambient caps (`-s` loads session env; `-u USER` skips `setpriv`/`-s`) |
| `d_commit [IMAGE[:TAG]]` | Commit the selected container (default: `$d_commit_image`, preferred by `d_run`) |
| `d_commit_watch [IMAGE[:TAG]]` | Auto-commit whenever `vnc-pkg` writes `commit-requested` |
| `d_uncommit` | Untag `$d_commit_image` so the next `d_run` uses the built image |
| `d_img_list_in [SRC] [ARGS...]` | List images in `SRC`'s nested Podman (`@`/default: selected instance; running/stopped container or home path) |
| `d_img_pull_from SRC IMG [DEST]` | Stream an image from `SRC`'s nested Podman into host Podman (`:tag` shorthand supported) |
| `d_img_push_to DST [IMG] [DEST]` | Stream a host image (default `$_d_image:$_d_tag`) into `DST`'s nested Podman |
| `d_podman_remote [add\|rm\|ls] [NAME]` | Start `vnc-podman-sock` in the selected `d_ssh=1` instance and register it with host `podman system connection` |
| `d_chrome [URL...]` | Start Chrome/Canary/Chromium on the desktop with loopback DevTools port |
| `d_chrome_mcp` | Print the `claude mcp add` command for the selected instance's Chrome |
| `d_devtools CMD [ARGS...]` | Run `chrome-devtools` CLI commands inside a `devtools` instance |
| `d_all N [TARGET...]` | Build and run all (or listed) targets starting at instance `N` |
| `d_screenshots N [TARGET...]` | Retake `docs/<distro>/<target>.png` using throwaway instance `N` |
| `d_test N [TARGET...]` | Build, run, and verify all (or listed) targets on throwaway instance `N` |
| `d_pod_create [N]` | Create pod `$d_pod` with instance `N`'s ports and `d_pod_ports`, without starting the desktop |
| `d_pod_ls` | List pods and their containers |
| `d_pod_rm [-f] [NAME]` | Remove pod `NAME` (default `$d_pod`) and its containers; homes and committed images are kept |
| `d_rm [-f] [--rm-home] [N]` | Remove container, committed image, **and per-instance home directory** (`-f` skips prompt; shared/custom homes are kept unless `--rm-home` is passed) |

### Common variables (`.env` or per-command)

See [`.env.example`](../.env.example) for a copyable template with these defaults commented out (`cp .env.example .env && chmod 600 .env`).

| Variable | Default | Purpose |
|----------|---------|---------|
| `VNC_PASSWORD` | *(required)* | First-boot VNC password (set in `.env`, never passed into container env) |
| `d_dotenv` | *(unset)* | Path to a `.env` file to source instead of `<repo>/.env` (useful for a shared read-only checkout) |
| `d_distro` | `ubuntu` | Distro: `ubuntu`, `debian`, `fedora`, `archlinux` (amd64 only), `nvpt` (NVIDIA PyTorch), `nvjax` (NVIDIA JAX), `nvcdl` (NVIDIA CUDA-DL) |
| `d_target` | `lxqt` | Stage, desktop, `devtools`, or `<desktop>-<agent>` (long or `oc`/`agy`/`cl`/`cx`) |
| `d_dir` | `${XDG_DATA_HOME:-$HOME/.local/share}/vnc-desktop` | Host root for instance homes and (by default) `apt-cache-<distro>/archives` |
| `d_cache_dir` | `$d_dir` | Host root for `apt-cache-<distro>/archives` (separate from homes, e.g. NFS) |
| `d_user` | `${USER:-ed}` | Container username (baked at `d_build` time) |
| `d_bind` | *(all interfaces)* | Bind address for published ports (`127.0.0.1` for localhost-only) |
| `d_registry` | `ghcr.io/edswarthout` | Registry prefix used by `d_pull` |
| `d_aptcaches[<name>]` | `${d_cache_dir:-$d_dir}/apt-cache-<name>/archives` | Override a package cache's path (name: see `d_aptcache_names`) |
| `d_aptcache_names[<distro>]` | the distro (`nvpt`/`nvjax`/`nvcdl`: `ubuntu`) | A distro's package cache, named after its image's os-release ID |
| `d_homes0[<distro>]` | `$d_dir` | Override the parent directory for a distro's instance homes |
| `d_home_name` / `d_home_dir` | *(empty: per-instance)* | Mount a named shared home (`<homes dir>/home-<name>`) or an explicit directory path (`d_home_dir` wins; strictly sequential across running containers) |
| `d_desktop` | *(empty: saved or `gnome`)* | Per-run desktop override (`gnome` or `lxqt`) for `d_target=desktops` / `desktops-host` |
| `d_host_home` / `d_host_home_mount` / `d_host_home_mode` | `1` / `/host/home` / `rw` | `d_target=desktops-host`: mount host `$HOME` (`1`, `0`/disabled, or `/path`) at `d_host_home_mount` (`rw` or `ro`) while keeping container `$HOME` isolated |
| `d_host_mounts` | `()` | `d_target=desktops-host`: array of extra host directory mounts (`SRC`, `SRC:ro\|rw`, `SRC:DST`, or `SRC:DST:ro\|rw`; bare `SRC` mounts at the same path `rw`) |
| `d_run_opts` | `("-d" "--cap-add=NET_RAW")` | Extra container-level `podman run` flags (non-conflicting with `--pod`: `-v`, `-e`, `--device`, caps, resource limits) |
| `d_podrun_opts` | `()` | Pod-or-run flags: passed to `podman pod create` with `d_pod` or `podman run` standalone (`--network`, extra `-p`, `--dns`, `--add-host`, `--userns=keep-id:...`) |
| `d_pids_limit` | `16384` | Process/thread limit per instance (shared with nested instances) |
| `d_dri_render` | *(empty: CPU)* | GPU render node for Wayland desktops: `auto` (Intel/AMD) or `/dev/dri/renderDNNN` |
| `d_pod` / `d_pod_ports` / `d_pod_share` | *(empty)* / `()` / `net` | Run the instance in podman pod `d_pod` (created if missing, with the instance's ports plus `d_pod_ports`); see [Run an instance](#run-an-instance) |
| `d_rdp` | `0` | Set `1` to publish `gnomewl`'s RDP port (`7450+N`) |
| `d_ssh` / `d_ssh_offset` | `0` / `1000` | Set `d_ssh=1` to publish an instance's SSH port (VNC port + `d_ssh_offset`) |
| `d_podman_sock` | `1` | With `d_ssh=1`, start the instance's Podman API socket (`vnc-podman-sock`) at boot so `d_podman_remote` connections survive restarts; `0`: only on demand |
| `d_cli_installers` | `1` | Overlay the `install_*` scripts (`container/cli-installers/`) after `d_pull`/`d_build`, before user-files; `0`: off |
| `d_user_files` / `d_user_files_dirs[<distro>]` | `0` / *(empty)* | Set `1` (repo `user_files/`) or a dir/tar path to auto-overlay `user_files.tar` after `d_pull`/`d_build` |
| `d_novnc_cert` / `d_novnc_key` | *(self-signed)* | Host PEM certificate/key copied into instances for trusted noVNC HTTPS |
| `d_gpu` | `auto` | NVIDIA distros (`nvpt`, `nvjax`, `nvcdl`) only: GPU via CDI (`auto`: when the host has a spec; `0`; `1`) |
| `d_nvidia_shm_size` | `8g` | NVIDIA distros only: `/dev/shm` size |
| `d_all_cmd` | `d_vnc` | Command `d_all` runs once each desktop is ready (empty for none) |
| `d_vnc_opts` / `d_rdp_opts` | `()` / `()` | Extra flags for `d_vnc` (`vncviewer`; nested defaults `-ShortcutModifiers=Ctrl,Shift,Alt` on 1.16+ or `-MenuKey=F9` on ≤1.15) and `d_rdp` (`xfreerdp3`) |
| `d_novnc_params` | *(empty)* | Optional query string appended by `d_novnc` (e.g. `resize=remote`; `password=` is refused) |
| `d_info_dir` | *(unset)* | Optional subdir of `$d_home` for `d_info` to list when it exists (e.g. `Projects`) |
| `d_shot_wait` | `30` | Extra settle seconds before screenshots in `d_screenshots` / `d_test` |
| `d_test_dir` / `d_test_keep` | `/tmp/d_test` / *(unset)* | `d_test` log directory; set `d_test_keep=1` to keep test instances |
| `d_description` | *(from `d_descs`)* | Override `org.opencontainers.image.description` label on `d_build` |
| `d_chrome_bin` / `d_chrome_port` | `google-chrome` / `9222` | Browser binary (`google-chrome-canary`, `chromium`) and loopback DevTools port |
| `d_devtools_opts` | *(empty)* | Extra flags for `d_chrome_mcp` and `d_devtools` (e.g. `(--autoConnect)`) |

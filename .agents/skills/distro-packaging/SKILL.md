---
name: distro-packaging
description: >-
  Reference for Layer 1 distro Containerfiles (container/deb/Containerfile for Ubuntu 26.04
  and Debian 13, container/fedora/Containerfile for Fedora 45, container/archlinux/Containerfile
  for Arch Linux), stages base -> vnc -> browser, shared per-distro package caches,
  user_files.tar, CLI installers, and distro-specific packaging quirks. Use when editing
  base/vnc/browser stages, package lists, shared caches, or adding a new distro.
---

# Distro Base Stages & Packaging

Layer 1 builds `base` → `vnc` → `browser` for each distro:
- `container/deb/Containerfile` — shared by Ubuntu 26.04 (`2604`) and Debian 13 trixie (`13`)
  via `ARG DISTRO` and `ARG USER_FILES_GLOB`. Package lists are **sorted**.
- `container/fedora/Containerfile` — Fedora 45 (`45`, `registry.fedoraproject.org/fedora:45`, dnf5).
- `container/archlinux/Containerfile` — Arch Linux (rolling, no version suffix, **amd64 only**,
  unset on `aarch64` in `env.rc`; pacman, Chromium in `browser`).

## 1. Shared per-distro package caches
- NFS-shareable bind mounts (not buildah cache mounts): host `$d_dir/apt-cache-<distro>/archives`
  (or `d_aptcaches[<distro>]`) mounted at `/var/cache/apt-<distro>` (apt `.deb`s, dnf
  rpms+metadata, pacman packages).
- A cache is named after its image's os-release ID: the distro, unless
  `d_aptcache_names[<distro>]` says otherwise (the NVIDIA NGC distros use `ubuntu`'s;
  Ubuntu's single pool keeps 24.04 and 26.04 .debs apart by file name).
- `d_run` mounts every cache that exists, once each, so nested builds reuse them.
- Every package-install `RUN` MUST end with its distro's cleanup tail:
  - **Ubuntu / Debian**:
    `&& { mountpoint -q /var/cache/apt-${DISTRO} || apt-get clean; } && rm -rf /var/lib/apt/lists/* /var/cache/apt/*.bin`
  - **Fedora**:
    `&& { mountpoint -q /var/cache/apt-fedora || dnf clean all; }`
  - **Arch**:
    `&& { mountpoint -q /var/cache/apt-archlinux || rm -rf /var/cache/apt-archlinux/*; } && rm -rf /var/lib/pacman/sync/*`

## 2. Shared tools, `user_files.tar`, and CLI installers
- **User/UID/GID**: passed as build args `USERID`, `USER_UID`, `USER_GID` so
  `PODMAN_USERNS=keep-id` lines up for any host user. Scripts use `$USERID` / `$SUDO_USER`,
  never a literal `ed`.
- **No general root**: no `sudo` group or blanket rule; sudoers allows only
  `/usr/local/sbin/nested-subids ""` (no args) and `/usr/local/sbin/vnc-pkg`.
- **Shared CLI tools in `base`**: `fd`/`fd-find`, `fzf`, `zstd`, `inotify-tools` (for
  `d_commit_watch`), `btrfs-progs` (for Omarchy's btrfs rootfs), FreeRDP 3 `xfreerdp3` (for
  `d_rdp`; Fedora's `xfreerdp` gets an `xfreerdp3` symlink), Dropbear + `sftp-server` (SSH,
  see `add-user-sshd` skill), `/usr/local/bin/vnc-podman-sock` (`container/vnc-podman-sock`,
  on-demand systemd-less `podman system service` socket), and `uv` in user-writable
  `/opt/uv/bin` (on `PATH`, with
  `uv-receipt.json` in `/etc/skel/.config/uv/` so `uv self update` works on fresh homes).
- **VNC stage**: `openssl` (self-signed noVNC TLS cert on first boot), `vncserver-wrapper`
  at `/usr/local/bin/vncserver`, `xdotool`, and TigerVNC 1.16.2+ viewer (`vncviewer` with
  `Ctrl+Alt+G` windowed grab): Fedora 45 and Arch ship 1.16.2 in-distro; `deb/Containerfile`
  builds `vncviewer` 1.16.2 from upstream source in a multi-stage `vncviewer-build` stage
  (Ubuntu 26.04 / Debian 13 ship 1.15); `nvidia/Containerfile` installs SourceForge's
  `ubuntu-24.04LTS/{amd64,arm64}` `xtigervncviewer` 1.16.2 `.deb`.
- **`$HOME` installers (`container/cli-installers/`)**: scripts follow
  `install_<type>_<name>` (`app`, `browser`, `cli`, `server`; `desktop` is reserved for
  Desktop Environments, enforced by `tests/shellcheck.sh`; use `agy` for any user-entered
  reference to Antigravity). They are **not** in the distro stages:
  `container/cli-installers/{Containerfile,env.rc}` overlays `install_*` into
  `/usr/local/bin` on the image `d_build`/`d_pull` produces (top-level target only, last
  before the user-files overlay; `d_cli_installers=0` off, `d_build_cli_installers`
  reapplies; the release workflows add the same step), so editing an installer rebuilds
  one small layer. They are self-contained: no lookups relative to their own path and no
  calls to sibling installers (checked by `tests/shellcheck.sh`), so they run from
  anywhere. Run by user into the home volume (self-updating or upgrade-in-place, never
  baked into images):
  - `cli`: `install_cli_claude`, `install_cli_agy`, `install_cli_opencode`,
    `install_cli_codex`, `install_cli_grok`
  - `app`: `install_app_agy`, `install_app_claude`, `install_app_codex`,
    `install_app_cursor`, `install_app_opencode`, `install_app_podman`,
    `install_app_tether`
  - `browser`: `install_browser_helium` (Widevine is left to Helium's own opt-in prompt)
  - `server`: `install_server_openterminal`, `install_server_t3code` (T3 Code is a local
    web server controlling coding-agent CLIs), `install_server_selkies` (Selkies glibc
    bundle into `~/.local/opt/selkies`, launcher `selkies-server` on `:1` port `6081`)
- **`user_files.tar`** is no longer baked into Layer 1 (`base`); it is applied as a
  generic top-level overlay by `container/user-files/` (`d_build_user_files`, or
  automatically after `d_pull`/`d_build` when `d_user_files=1` or a dir/tar path). Never
  edit or print the user's `user_files/` directory.

## 3. Architecture neutrality
- Ubuntu, Debian, Fedora, and Google Chrome all build on `amd64` and `arm64`
  (`dpkg --print-architecture` / `uname -m`). Keep changes architecture-neutral; only Arch
  is `amd64`-only.

## 4. Distro-specific quirks
- **Fedora 45**:
  - Named packages (not `@*-desktop` groups), `install_weak_deps=False`.
  - `TMPDIR=/tmp` in `nested.conf`.
  - `pasta` hard-linked if symlinked.
  - `xfreerdp` symlinked to `xfreerdp3`.
- **Arch Linux**:
  - Always `pacman -Syu` (never partial upgrades).
  - `DownloadUser` commented out in `/etc/pacman.conf`.
  - `vnc-session` runs `eval "$(dbus-launch --sh-syntax)"` (Arch's `dbus-launch` lacks X11 support).
  - noVNC installed from tarball + `websockify` in a venv.
  - `pasta` hard-linked (Ubuntu host AppArmor profile path matching); `TMPDIR=/tmp` in `nested.conf`.
  - Chromium in `browser` configured via `/etc/chromium-flags.conf` (`--no-sandbox`) plus `/usr/local/bin/chromium` wrapper (conditional `--use-angle=swiftshader`, skipped on GPU-backed Wayland).

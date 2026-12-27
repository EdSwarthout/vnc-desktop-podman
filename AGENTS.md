# AGENTS.md — vnc-desktop-podman

Rootless-podman desktop images over TigerVNC/noVNC (and wayvnc/RDP for Wayland), with
Google Chrome (Chromium on Arch), coding-agent CLI installers, Dropbear SSH, `vnc-pkg`,
and nested rootless podman, in three layers:
- **distros** (`base` → `vnc` → `browser`): `ubuntu` (26.04), `debian` (13 trixie),
  `fedora` (45), `archlinux` (rolling, amd64 only) under `container/{deb,fedora,archlinux}/`.
- **NVIDIA NGC distros** (`container/nvidia/`, its `env.rc` sourced by the top-level one):
  `nvpt` (PyTorch), `nvjax` (JAX), and `nvcdl` (CUDA-DL base), building `browser` on the
  NGC image (Ubuntu 24.04) as stages `nvidia` + `<distro>`, with `lxqt`, `gnome`
  (Flashback), `lxqt-antigravity`, and `gnome-antigravity` layered on top; GPU (`d_gpu`),
  Dropbear SSH (`d_ssh=1`), `uv` (`/opt/uv`), persistent `/etc/pip/constraint.txt` pins
  (`nvpt`/`nvjax`), and nested podman; `gnome-antigravity` published to GHCR.
- **desktops** on `browser`: `container/<desktop>/Containerfile` (one stage per `<distro>`):
  Ubuntu `xfce`, `lxqt`, `gnome` (Flashback), `kde`, `mate`, `cinnamon`, unified `desktops`
  (`container/desktops/`: GNOME Flashback + LXQt X11 with `d_desktop` and `vnc-switch-desktop`),
  host-mounted `desktops-host` (`container/desktops-host/`: thinly layered on `desktops`,
  mounts host `$HOME` at `/host/home` + `d_host_mounts` with an isolated container `$HOME`),
  Wayland `labwc` and `gnomewl`; Debian `gnome` (Shell); Fedora `xfce`, `lxqt`; Arch
  `openbox`, Wayland `labwc`, `hyprland` (GPU only); NVIDIA NGC (`nvpt`, `nvjax`, `nvcdl`)
  `lxqt`, `gnome` (Flashback), unified `desktops`, `desktops-host`.
- **agent desktops** `<desktop>-<agent>`: `container/<agent>/Containerfile`:
  `lxqt-opencode` (Ubuntu, Fedora), `lxqt-antigravity` (Ubuntu, Fedora, `nvpt`, `nvjax`,
  `nvcdl`), `gnome-opencode` (Ubuntu), `gnome-antigravity` (Ubuntu, `nvpt`, `nvjax`,
  `nvcdl`), `gnome-claude` (Ubuntu), `lxqt-codex` (Ubuntu, Fedora), `gnome-codex` (Ubuntu,
  Debian), `gnome-grok` (Ubuntu); plus `devtools` (`container/chrome/` on Ubuntu's `gnome`).
- **overlays** on the image `d_build`/`d_pull` produces, in order: `container/cli-installers/`
  (the `install_<type>_<name>` scripts into `/usr/local/bin` where `<type>` is `app`,
  `browser`, `cli`, or `server` — `desktop` is reserved for Desktop Environments; on by
  default) then `container/user-files/` (`user_files.tar`; opt-in).
- **pods**: `d_pod=NAME d_run` runs an instance in a podman pod with its sidecars
  (`container/pod/env.rc`, through `d_run`'s `_d_run_net` hook; see `runtime-and-env`).

Images are tagged `vnc-desktop-<distro>:<target>[-<version>]` (`2604`, `13`, `45`, or none
for Arch). Build sources live under `container/` (build context is always the repo root,
allow-listed in `.containerignore`); top-level has `env.rc`, `.env` (gitignored),
`README.md` (short overview), `docs/README.md` (full guide; also
`docs/FAQ.md`, `docs/NVIDIA-NGC-Getting-Started.md`, `docs/Desktop-Screenshot-Examples.md`,
`docs/Advantages-article.md`), `TODO.md` (open
issues), `tests/`, `user_files/`, `chrome/`, and `.github/workflows/` (`ci.yml`;
`release-images.yml` publishes Ubuntu `gnome-<agent>` and `release-nvidia-images.yml`
publishes NVIDIA NGC `gnome-antigravity` images to GHCR).

## On-demand skills (`.agents/skills/`)
Detailed runbooks and subsystem references live in `.agents/skills/` (auto-discovered by
Antigravity and OpenCode, and by Claude Code via `.claude/skills`; load only what matches
your task):

| Skill | Load when working on… |
|---|---|
| `self-contained-layer` | Adding a self-contained `container/<name>/` layer (`<name>-start.sh`, `env.rc` table extensions & `eval` function wrapping, `.containerignore`, CI) |
| `runtime-and-env` | `env.rc`, port & instance naming, `start.sh`, `vncserver-wrapper`, `vnc-pkg`/`d_commit`, `nested-subids`, TLS/passwords, `d_bind`/networking |
| `distro-packaging` | Layer 1 `deb`/`fedora`/`archlinux` Containerfiles (`base`/`vnc`/`browser`), shared package caches, CLI installers, distro quirks |
| `add-desktop` | Adding/modifying X11 desktops, sessions, panel defaults, screen-lock prevention, gallery screenshots (`references/desktop-specifics.md`) |
| `wayland-desktops` | `labwc`, `hyprland`, `gnomewl`, `vnc-wayland`, `d_rdp`, `d_dri_render` GPU passthrough (`references/{labwc-hyprland,gnomewl,gpu-render-node}.md`) |
| `add-agent-desktop` | Adding/modifying `<desktop>-<agent>` images, Electron wrappers, SDK venvs, keyrings (`references/existing-agents.md`) |
| `add-user-sshd` | Dropbear user SSH server (`container/sshd/`), `d_ssh`/`d_ssh_enroll`, SFTP/SCP, SSH session PATH/env |
| `automating-chrome` | `d_chrome`/`d_devtools`/`d_chrome_mcp`, `devtools` image (`container/chrome/`), Playwright/Puppeteer/Lighthouse |
| `nvidia-ngc` | NVIDIA NGC distros (`container/nvidia/`: `nvpt`, `nvjax`, `nvcdl`), NGC Python pins, Agent Desktops on NGC, Dropbear SSH, GPU via CDI (`d_gpu`) and host setup |
| `nvidia-ngc-docs` | User-facing documentation, tutorials, articles, and usage examples combining NVIDIA NGC containers with `vnc-desktop-podman` |
| `container-user-experience` | Auditing and improving the end-user experience inside running containers (first-boot friction, persistence, in-container agent/dev tools & upstream skills, user docs) |
| `nested-testing` | Building, running, screenshotting, `shellcheck`, `tests/test_env.sh`, and `d_test` inside nested podman |

## Where you are probably running
Coding agents usually run *inside* an instance with this repo on the home volume. When
`$container` is set, `env.rc` switches to nested paths (`d_dir=/home/$d_user/Containers`,
`<parent_port>-<short_distro>-<short_target>-<port>`, `/var/cache/apt-<distro>`, no
`--hostname`), so `d_build`/`d_run` target nested podman, never the host's. Host NFS paths,
other UIDs, and host `pids.max` are not testable nested — say so instead of guessing.

## Core invariants (don't undo without asking)
- **Home is a volume** (`$d_home` → `/home/$d_user`): build-time files in `/home/$USERID`
  are hidden; per-user setup belongs in idempotent first-boot logic or runtime. Never edit
  or print `user_files/`.
- **Never leak secrets**: never put `VNC_PASSWORD` in container env or command lines, and
  **never print `$VNC_PASSWORD` or `.env`** (pass secrets on stdin or mode-600 files).
- **No general root**: no `sudo` group or blanket rule; sudoers allows only
  `/usr/local/sbin/nested-subids ""` and `/usr/local/sbin/vnc-pkg`. `sudo -n true` stays refused.
- **Dynamic user/UID/GID**: pass `USERID`/`USER_UID`/`USER_GID` build args; use `$USERID` /
  `$SUDO_USER` in scripts, never a literal `ed`.
- **Shared per-distro package caches**: bind-mounted at `/var/cache/apt-<distro>`; every
  package `RUN` keeps its distro's cache cleanup tail (`mountpoint -q ... || <clean>`).
- **No screen locking on any desktop**: container user has no password to unlock; always
  verify with `tests/lock.sh`.
- **Architecture-neutral**: keep changes working on both `amd64` and `arm64` (only Arch is
  `amd64`-only).
- **New stage/layer directories are self-contained**: keep layer runtime setup and `env.rc`
  extensions in `container/<name>/` (`<name>-start.sh`, `env.rc` sourced at the end of
  top-level `env.rc`), not in shared `container/start.sh` or top-level `env.rc` functions
  (see `self-contained-layer` skill).
- **No legacy compatibility needed**: prefer the clean scheme.
- **Naming conventions**: `$HOME` installers in `container/cli-installers/` follow
  `install_<type>_<name>` (`app`, `browser`, `cli`, `server`; `desktop` is reserved for
  Desktop Environments, enforced by `tests/shellcheck.sh`). Use `agy` for any
  user-entered reference to Antigravity (e.g. `install_app_agy`, `install_cli_agy`,
  `*-agy` target aliases).
- **Docs, CI, and git**:
  - Any new `COPY` source needs a `!` line in `.containerignore`; new shell scripts go in
    a list in `tests/shellcheck.sh` (CI runs it). Keep `bash tests/shellcheck.sh`
    (0 warnings), `bash tests/test_env.sh` and `bash tests/doc_paths.sh` passing.
  - Update `docs/README.md` (and `README.md`, `AGENTS.md`, or relevant skills) for
    user-visible or structural changes. AGENTS.md stays a short index: details go in the
    skill that owns them (port table: `runtime-and-env`; per-desktop and per-agent notes:
    the `references/` of `add-desktop` and `add-agent-desktop`).
  - Commit only when asked, directly on `main` (no feature branches; `research/*` are
    historical snapshots), include a `Co-Authored-By` trailer (see
    `.agents/rules/git-commits.md`), and **never push**.

## Universal gotchas
- `[ -s FILE ]` is always false on `/proc` files (size 0): read content instead.
- `localhost` may resolve to `::1` first: use `127.0.0.1` for IPv4 checks/connections.
- `pgrep NAME` matches only the first 15 chars: use `pgrep -f` for longer names.
- `sed` succeeds on zero matches: pair Containerfile `sed` edits with `grep -q` assertions.
- GSettings overrides only affect defaults: test on a fresh home.
- EAGAIN thread/process spawn errors (`tokio` panics, etc.) hit outer cgroup `pids.max`
  (`d_pids_limit=16384`); nested containers share the parent's cgroup.
- `SHELL` isn't set by podman: `start.sh` exports it from passwd; `podman exec` lacks it.
- `--cap-add=NET_RAW` creates ambient caps for non-root, breaking `bwrap`/glycin/GTK icons:
  use `d_exec` (or `setpriv --inh-caps=-all --ambient-caps=-all`) instead of plain `podman exec`.
- `podman exec` puts `/usr/local/sbin` before `/usr/local/bin` on `PATH` (handled in `vnc-pkg`).
- `podman commit` defaults to OCI format (rejects `-m`; use `--pause=false` nested).

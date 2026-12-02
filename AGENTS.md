# AGENTS.md — vnc-desktop-podman

Rootless-podman images over TigerVNC/noVNC, with Google Chrome (Chromium on Arch),
coding-agent CLI installers, `vnc-pkg`, and nested rootless podman, in three layers:
- **distros** `ubuntu` (26.04), `debian` (13 trixie), `fedora` (45), `archlinux` (rolling):
  `container/deb/Containerfile` (shared by Ubuntu and Debian via `DISTRO`/`USER_FILES_GLOB`),
  `container/fedora/Containerfile`, `container/archlinux/Containerfile`, stages `base` → `vnc` → `browser`;
- **desktops** on a distro's `browser`: `container/<desktop>/Containerfile`, one stage per
  distro that has it: Ubuntu `xfce`, `lxqt`, `gnome` (Flashback), `kde`, `mate`, `cinnamon`,
  and Wayland `labwc` (wayvnc), `gnomewl` (GNOME Shell 50 over RDP in VNC);
  Debian `gnome` (Shell); Fedora `xfce`, `lxqt`; Arch `openbox`, Wayland `labwc`, `hyprland` (GPU only);
- **agent desktops** `<desktop>-<agent>` on a desktop: `container/<agent>/Containerfile`:
  `lxqt-opencode`, `lxqt-antigravity` (Ubuntu, Fedora), `gnome-opencode`,
  `gnome-antigravity`, `gnome-antigravity_IDE`, `gnome-claude` (Ubuntu); `lxqt-codex` (Ubuntu, Fedora),
  `gnome-codex` (Ubuntu, Debian); an agent's `ubuntu` stage works on any
  Ubuntu desktop (`BASE` is the desktop image);
plus `devtools` (`container/chrome/`, Chrome automation on Ubuntu's `gnome`).

Images are tagged `vnc-desktop-<distro>:<target>[-<version>]` (Ubuntu `2604`, Debian `13`,
Fedora `45`, Arch rolling/none). Everything images build from lives under `container/`;
the top level has user-facing files (`env.rc`, `.env`, `README.md`, `docs/`, `tests/`,
`user_files/`, `chrome/`). `README.md` is a short overview; the full user guide (setup,
images, options) is `docs/README.md`.

## On-demand skills (`.agents/skills/`)
Detailed procedural runbooks live in `.agents/skills/` (discovered automatically by
Antigravity and OpenCode, and by Claude Code through the `.claude/skills` symlink; read
directly if using an agent that doesn't auto-load them):
- `.agents/skills/nested-testing/SKILL.md` — building, running, screenshotting, and testing
  changes inside a nested podman instance.
- `.agents/skills/add-desktop/SKILL.md` — checklist for adding a distro desktop or a new
  distro stage to an existing desktop.
- `.agents/skills/wayland-desktops/SKILL.md` — the Wayland desktops (`labwc` over wayvnc,
  `hyprland` nested in labwc on a GPU render node, `gnomewl` over the RDP-in-VNC bridge):
  how they work, traps, testing, open work.
- `.agents/skills/add-agent-desktop/SKILL.md` — checklist for adding an agent desktop
  (`<desktop>-<agent>`).
- `.agents/skills/add-user-sshd/SKILL.md` — running an SSH server (Dropbear; OpenSSH notes)
  as the container user (port 2222, keys only, host key in the home, session environment,
  sftp/scp) in a distro or layer, the `d_ssh`/`d_ssh_enroll` helpers, known_hosts traps,
  and testing.
- `.agents/skills/automating-chrome/SKILL.md` — driving Chrome/Canary/Chromium in instances
  (`d_chrome`, `d_devtools`, `d_chrome_mcp`), the `devtools` image, `cd4a/config.json`,
  `install_chrome_devtools`, and testing changes.

## Repository layout

Under `container/` (build context is always the repo root):
- `deb/Containerfile` — shared by Ubuntu 26.04 and Debian 13 trixie (`ARG DISTRO`,
  `ARG USER_FILES_GLOB`), stages `base` → `vnc` → `browser`. Package lists are **sorted**.
- `fedora/Containerfile` — Fedora 45 (`registry.fedoraproject.org/fedora:45`), dnf5.
- `archlinux/Containerfile` — Arch Linux (rolling, amd64 only), pacman, Chromium in `browser`.
- `xfce/`, `lxqt/`, `gnome/`, `kde/`, `mate/`, `cinnamon/`, `openbox/`, `labwc/`,
  `gnomewl/`, `hyprland/` — desktop `Containerfile`s (`ARG BASE`, one stage per supported distro named
  `<distro>`). `gnomewl/` also holds `vnc-session`, `mock-logind.py`,
  `mock-session-manager.py` and `grd-set-credentials` (libsecret; stores grd's RDP
  credentials from stdin, as `grdctl rdp set-credentials` segfaults without a tty).
  `hyprland/` holds `vnc-session` (labwc headless on the render node, Hyprland nested in
  it), `hyprland.lua` and `labwc-rc.xml` (the parent's config). `labwc/` holds its
  `rc.xml`, `menu.xml`, `autostart` and `labwc-no-file-caps.hook` (Arch).
- `opencode/`, `antigravity/`, `antigravity_IDE/`, `claude/`, `codex/` — agent desktop `Containerfile`s + `README.md`
  (keep `docs/README.md`'s Agent desktops table in sync).
  - `opencode`: Electron `.deb`/`.rpm` from opencode.ai's "latest" URL (not GitHub);
    shared `setup-opencode.sh` installs `/usr/local/bin/ai.opencode` (`--no-sandbox
    --password-store=basic`), patches `.desktop` files, symlinks `opencode` to
    `/opt/OpenCode/resources/opencode-cli`. App copies CLI (~240 MB) to
    `~/.config/ai.opencode.desktop/cli/<ver>/` on start; updater can't run without root.
  - `antigravity`: shared `app` stage (tarball from hub updater `/releases` JSON,
    `ANTIGRAVITY_VERSION`/`ANTIGRAVITY_TGZ` override, `linux-x64`/`linux-arm`, `ldd` check,
    wrapper + `antigravity.desktop`, Python SDK `google-antigravity` in user-owned
    `/opt/venv` with `uv` in `/opt/uv`); `ubuntu` and `fedora` are `FROM app`.
  - `antigravity_IDE`: self-contained layer (`Containerfile`, `env.rc` sourced at the end
    of top-level `env.rc`, `README.md`) for `d_target=gnome-antigravity_IDE` /
    `gnome-agyide`; wraps `_d_distro` to build `ubuntu` on top of `<desktop>-antigravity`,
    adding Antigravity IDE from Google's `antigravity-debian` apt repo wrapped as
    `/usr/local/bin/antigravity-ide` + `antigravity-ide.desktop` while preserving the
    App's `antigravity` and `.desktop`.
  - `claude`: `ubuntu` on `gnome` only (beta); Anthropic apt repo + `gnome-keyring` +
    wrapper seeding a passwordless plaintext keyring when `~/.local/share/keyrings/default`
    is absent.
  - `codex`: `ubuntu`/`debian` `.deb` and `fedora` `.rpm` stages for OpenAI's ChatGPT
    desktop app with Codex (preview); wraps Electron for rootless use. `install_codex` in
    `cli-installers/` installs the standalone Codex CLI.
- `chrome/Containerfile` — `d_target=devtools` (`ubuntu` on `gnome`): Chrome Canary
  wrapper, `ffmpeg`, `socat`, global npm tools
  (`chrome-devtools-mcp`, `@playwright/mcp`, `puppeteer-core`, `playwright-core`,
  `lighthouse`, `NODE_PATH`), user-owned `/opt/uv` + `/opt/venv` (`playwright`),
  `/etc/skel/.config/cd4a/config.json` (`--no-sandbox` default), and
  `install_chrome_devtools`.
- `cli-installers/` — `install_claude`, `install_agy`, `install_opencode`, `install_codex`,
  `install_grok`, `install_t3code`: copied to `/usr/local/bin` in every `browser` stage; run by user into
  home volume, self-updating.
- `sshd/` — the user's SSH server, Dropbear, in every distro's `base` stage (so every
  stage, desktop, agent desktop and `devtools`). Packages in `base`'s list: Ubuntu/Debian
  `dropbear-bin` + `openssh-sftp-server`; Fedora `dropbear` (requires systemd, ~24 MB on
  `base`; `vnc` pulls it in anyway) + `openssh-server` (only for
  `/usr/libexec/openssh/sftp-server`); Arch `dropbear` (+ `openssh`, already there).
  `sshd-setup` (build time, every distro, after the packages; Arch passes
  `/usr/lib/ssh/sftp-server`): reads Dropbear's compiled-in sftp-server path from the
  binary and links the given one there if missing, checks `scp` (legacy `scp -O`) and that
  no host keys are baked in, links `session-env.sh` as `/etc/profile.d/00-vnc-sshd-path.sh`,
  starts dropbear once on a throwaway key. `sshd-start.sh` (`base`'s `CMD`, inherited:
  strips ambient caps, makes the host key in
  `~/.config/vnc-desktop/sshd/`, runs `dropbear -F -E -s -w -g -e -K 15 -p 2222` (keys
  only, no root, the container's env passed on: `-e`, minus `VNC_PASSWORD`) in a restart
  loop, then execs the untouched `start.sh`; without dropbear only `start.sh`). Dropbear
  still sets its compiled-in `PATH` (Fedora's: `/usr/bin:/bin`), so `sshd-start.sh` passes
  the container's as `VNC_SSH_PATH` with `BASH_ENV=…/session-env.sh`, which puts it back
  once (`bash -c` and login shells) and unsets both;
  `env.rc` (sourced last by the top-level `env.rc`: `d_ssh_distros`, `d_ssh=1` makes `d_run`
  (wrapped via `eval`) publish <VNC port>+`d_ssh_offset` (1000) → 2222, `d_ssh`,
  `d_ssh_enroll`). See `.agents/skills/add-user-sshd/SKILL.md`.
- `vncserver-wrapper` — `/usr/local/bin/vncserver` in every `vnc` stage; foreground
  `Xtigervnc`/`Xvnc` + `xstartup`, sets `XDG_SESSION_TYPE=x11` etc., exits when either ends.
- `vnc-wayland` — `/usr/local/bin/vnc-wayland` in `labwc` and `hyprland`; `start.sh` runs it
  instead of `vncserver` when present: `dbus-launch`, the image's `vnc-session` (compositor
  on wlroots' headless backend, socket `wayland-0`), `wlr-randr`, `wayvnc` on 5901 (user +
  password, RSA key in `~/.config/wayvnc/`) on `VNC_WAYLAND_SERVE=<socket>:<output>`
  (hyprland: `wayland-1:WAYLAND-1`, also the session's `WAYLAND_DISPLAY`); wayvnc is
  restarted while the session lives (5 quick failures give up); exits when the session
  ends. `WAYVNC_RELAX_ENCRYPTION=false` drops Apple DH (noVNC's login; unused).
- `start.sh` — entrypoint (under `--init`, `set -e`): strips ambient caps (`setpriv`),
  exports `$SHELL` from passwd, first-boot home seeding (`/etc/skel`, guarded `~/.local/bin`
  PATH, `user_files.tar`, `D_NAME` prompt), runs `sudo /usr/local/sbin/nested-subids`,
  converts/deletes `passwd.init`, starts `vncserver -fg` (or `vnc-wayland` when present) +
  `websockify` (HTTP + HTTPS; or `sleep infinity` for `base`).
- `nested-subids` — `/usr/local/sbin/nested-subids`, run via `sudo` at boot to fit
  `/etc/subuid`/`/etc/subgid` and `newuidmap`/`newgidmap` file caps to the container.
- `vnc-pkg` — `/usr/local/sbin/vnc-pkg` (sudo-allowed) + `/usr/local/bin/vnc-pkg` wrapper:
  `vnc-pkg {upgrade|install PKG...|remove PKG...}` for repo packages across apt/dnf/pacman;
  strict package-name validation, cleans cache/lists, drops root via `setpriv` to write
  `~/.config/vnc-desktop/{pkg.log,commit-requested}` for `d_commit` / `d_commit_watch`.
  `d_commit` writes the instance's own tag `<image>:<tag>-<VNC port>` (`$d_commit_image`),
  never the built `<image>:<tag>`: `d_run`/`d_run_cmd` start it when it exists (warning
  when the built image is newer), `d_uncommit` and `d_rm` remove it, `d_test` and
  `d_screenshots` ignore it (`d_use_commit=0`). Desktops and agents build on the built
  images only. Open issues: `TODO.md`.

Top-level files:
- `env.rc` — host/nested bash helpers (`d_0`, `d_pull`, `d_build`, `d_build_fresh`, `d_select`,
  `d_run_new`, `d_run`, `d_run_cmd`, `d_vnc`, `d_novnc`, `d_logs`, `d_commit`,
  `d_commit_watch`, `d_uncommit`, `d_exec`, `d_rdp`, `d_ssh`, `d_ssh_enroll`, `d_all`, `d_screenshots`, `d_test`,
  `d_rm`). Maps `ubuntu`/`debian` → `deb/` and `devtools` → `chrome/` via `d_dirs`. Labels every built
  image with `org.opencontainers.image.description` from `d_desc_distros`/`d_descs` (**add
  new distros/targets there**).
- `.containerignore` — allow-list for repo-root build context (`LICENSE`,
  `container/{start.sh,nested-subids,vnc-pkg,vncserver-wrapper,vnc-wayland,cli-installers,chrome/install_chrome_devtools,opencode/setup-opencode.sh,codex/setup-chatgpt.sh,archlinux/neatvnc-rebuild,sshd/{sshd-start.sh,sshd-setup,session-env.sh}}`,
  the `gnomewl/` scripts, the `labwc/` and `hyprland/` files, `user_files`). **Any new `COPY` source needs a `!` line here.**
- `chrome/env.rc` — sourced by `env.rc`: `d_chrome`, `d_chrome_mcp`, `d_devtools`;
  `container/sshd/env.rc` after it.
- `tests/` — `tests.sh` (nested podman), `test_env.sh` (stubbed-`podman` unit tests, run in
  `.github/workflows/ci.yml` with `shellcheck`), `screenshot.sh`, `lock.sh`,
  `wayvnc_pointer.sh` + `rfb_pointer.py` (`d_test` on wayvnc desktops: a second, login-free
  wayvnc on 127.0.0.1:5999 inside the instance; pointer moves must bring frame updates).
- `docs/` — `README.md` user guide, `Desktop-Screenshot-Examples.md` screenshot gallery
  (`docs/<distro>/<target>.png`) and `Advantages-article.md`.
- `.env` — local `VNC_PASSWORD` and overrides (gitignored; **never commit or print**).

## Where you are probably running
Coding agents usually run *inside* an instance with this repo on the home volume. When
`$container` is set, `env.rc` switches to nested paths (`d_dir=/home/$d_user/Containers`,
instance `<parent_port>-<short_distro>-<short_target>-<port>`, `/var/cache/apt-<distro>` cache mounts, no
`--hostname`), so `d_build`/`d_run` operate on the nested podman, never the host's. Host
NFS paths and other UIDs are not testable inside an instance — say so instead of guessing.
See `.agents/skills/nested-testing/SKILL.md` for full testing commands.

## Design decisions (don't undo without asking)
- **Home is a volume** (`$d_home` → `/home/$d_user`). Build-time files in `/home/$d_user`
  are hidden; per-user setup belongs in `start.sh` (idempotent first-boot guards) or
  runtime. Optional `user_files/<distro>/` (gitignored, user's private files — don't edit
  or print) is packed into `/usr/local/share/user_files.tar` via bracket-glob `COPY` with
  `LICENSE` sentinel and unpacked on first boot over `/etc/skel`.
- **Agent CLIs** (`install_claude`, `install_agy`, `install_opencode`, `install_codex`,
  `install_grok`, `install_t3code`) install at runtime into the home volume, not baked into images. Shared
  CLI tools (`fd`/`fd-find`, `fzf`, `zstd`, `inotify-tools` for `d_commit_watch`,
  `btrfs-progs` for Omarchy's btrfs rootfs, FreeRDP 3 `xfreerdp3` for `d_rdp`; Fedora's
  `xfreerdp` gets an `xfreerdp3` symlink, Dropbear and an `sftp-server` for SSH) live in
  `base`; `featherpad` in `lxqt`. Grok
  and T3 Code are CLI installers only (no agent desktops).
- **Shared per-distro package caches** (NFS-shareable, not buildah cache mounts): host
  `$d_dir/apt-cache-<distro>/archives` (or `d_aptcaches[<distro>]`) mounted at
  `/var/cache/apt-<distro>` (apt `.deb`s, dnf rpms+metadata, pacman packages). `d_run`
  mounts every cache that exists for nested builds. Every package `RUN` keeps its distro's
  cleanup tail (`mountpoint -q /var/cache/apt-<distro> || <clean>` + remove lists/sync DBs).
- **VNC password** never goes in the container env: `d_run` writes mode-600 `passwd.init`
  (or nested copies parent's `passwd`); `start.sh` runs `vncpasswd -f`, deletes
  `passwd.init`, and unsets `VNC_PASSWORD`. On that first boot it also writes mode-600
  plaintext copies where an image needs them: `~/.config/tigervnc/passwd.plain` (images
  with `vnc-wayland`: wayvnc's login, TigerVNC's `passwd` keeps 8 characters) and
  `~/.config/vnc-desktop/rdp-pass` (images with gnome-remote-desktop; else `gnomewl`'s
  session makes a random one). Passwords go to helpers on stdin, never on a command line.
- **No general root for the user**: no `sudo` group or blanket rule; sudoers allows only
  `/usr/local/sbin/nested-subids ""` (no args) and `/usr/local/sbin/vnc-pkg` (strictly
  validated repo package upgrade/install/remove). `sudo -n true` stays refused.
- **User, UID, and GID** are build args (`USERID`, `USER_UID`, `USER_GID` from `$d_user`,
  `id -u`, `id -g`) so `PODMAN_USERNS=keep-id` lines up for any host user. Scripts use
  `$USERID` / `$SUDO_USER`, not a literal `ed`. `d_user` defaults to `${USER:-ed}` and
  `d_dir` to `${XDG_DATA_HOME:-$HOME/.local/share}/vnc-desktop` (override in `.env`).
- **Session comes from the image** (`/usr/local/bin/vnc-session`); `~/.config/tigervnc/xstartup`
  only runs it under `dbus-launch`, so homes work across images. Shared `vncserver-wrapper`
  is used everywhere; `_d_session_sh` finds the session as its non-X-server child.
- **No screen locking on any desktop**: the container user has no password to unlock with.
  Always verify with `tests/lock.sh`.
- **Desktop specifics**:
  - Ubuntu `lxqt`: needs `breeze-icon-theme`, `libxcb-cursor0`, `lxqt-menu-data`, `openbox`,
    `qt6-svg-plugins` without recommends; drops panel `volume` plugin (red X, no audio).
  - Ubuntu `gnome`: GNOME Flashback (Shell 50 is Wayland-only/needs logind); `vnc-session`
    starts `metacity`, `gnome-flashback`, `gnome-panel` directly; `vnc-logout.desktop`
    stands in for Log Out; `default-layout='gnome-flashback'`, `screensaver=false`.
    `seahorse` is included for keyring inspection.
  - Debian `gnome`: GNOME 48 X11 Shell with stand-in per-user system `dbus-daemon`
    (`/usr/local/share/vnc-system-bus.conf`), `--disable-acceleration-check`,
    `always-show-log-out=true`, trimmed dash favourites. No `claude-desktop`.
  - Ubuntu `kde`: Plasma X11 (`plasma-session-x11`, `kwin-x11`), kiosk lock restriction
    (`kdeglobals`, `kscreenlockerrc`), `vnc-desktop-launchers.js` drops Discover.
  - Ubuntu `mate`: `default-layout='default'` (Ubuntu's `familiar` has missing applets),
    `scrot` for screenshots, build asserts `! command -v mate-screensaver`.
  - Ubuntu `cinnamon`: `cinnamon2d` software session; `cinnamon-screensaver` removed from
    session components and D-Bus activation deleted.
  - Fedora: named packages (not `@*-desktop` groups), `install_weak_deps=False`,
    `startlxqt` in `lxqt-x11-session`, `xfce-polkit.desktop` removed, `TMPDIR=/tmp` in
    `nested.conf`, `pasta` hard-linked if symlinked.
  - Ubuntu `labwc` (Wayland): labwc on wlroots headless + `wayvnc` via `vnc-wayland`;
    pixman, or gles2 on a render node passed in (`d_dri_render`); no VncAuth, so `d_vnc` sets `VNC_USERNAME`/
    `VNC_PASSWORD` for TigerVNC 1.13+ (RA2) and noVNC 1.6 uses Apple DH; runtime dir
    `/tmp/runtime-<uid>`, socket `wayland-0`; `grim` (screenshots), `wtype` (`lock.sh`
    Wayland mode); menu Exit ends the session (`labwc --exit` needs `LABWC_PID`).
  - Ubuntu `gnomewl` (Wayland): `gnome-shell --headless --virtual-monitor` + gsd-* plugins
    started directly (gnome-session 50 needs systemd), private system bus + mock logind,
    mock `org.gnome.SessionManager` (Log Out → SIGTERM gnome-shell), grd in mirror mode
    (passwordless plaintext keyring, restarted when it exits: a client with the clipboard
    on aborts it in its FUSE clipboard), full-screen `xfreerdp3 /args-from:stdin` on Xvnc
    `:1` while the Shell lives. `vnc-session` then execs itself as the bridge loop so
    `/proc/<pid>/environ` (what `d_exec -s` copies) has `WAYLAND_DISPLAY`, Xwayland
    `DISPLAY=:0`, mutter's `XAUTHORITY`, `VNC_DISPLAY=:1`. `scrot` on `:1`, not
    `gnome-screenshot` (hangs). `lock.sh` bridge mode: xterm on the Shell, keys via
    xdotool on `VNC_DISPLAY` (through RDP). ~1.3 GB RSS, ~370 threads idle.
  - Arch Linux (amd64 only; unset on `aarch64` in `env.rc`): `pacman -Syu` only,
    `DownloadUser` commented out, `vnc-session` runs `eval "$(dbus-launch --sh-syntax)"`
    (Arch's `dbus-launch` lacks X11 support), noVNC tarball + websockify venv, `pasta`
    hard-linked (Ubuntu host AppArmor profile path matching), `TMPDIR=/tmp` in
    `nested.conf`, Chromium via `/etc/chromium-flags.conf`, custom Openbox `menu.xml`.
    Arch `labwc`: the `ubuntu` stage's files (menu: Chromium), plus
    `/etc/pacman.d/hooks/labwc-no-file-caps.hook` (`setcap -r`: Arch ships labwc with
    `cap_sys_nice=ep`, which a nested container can't grant, so exec fails; the build
    asserts no caps). Both Arch Wayland images replace `libneatvnc.so.*` with one built by
    `container/archlinux/neatvnc-rebuild` (stage `neatvnc-archlinux`: Arch's version + the
    upstream commits its tag lacks, e.g. `8057ec4`): Arch's neatvnc 1.0.3 (nettle 4.0)
    aborts on Apple DH, noVNC's only wayvnc login. A no-op once Arch has the fix.
    Arch `hyprland`: Hyprland 0.57.2 (aquamarine 0.16.0) can't render headless or on a bare
    render node, so `vnc-session` runs labwc headless on the node (`-C
    /etc/vnc-hyprland/labwc`: no decorations, maximize all) and Hyprland as its client
    (`wayland-1`); GPU only (pixman parent: "CBackend::create() failed!"), so
    `d_gpu_desktops` makes `d_run` refuse it without `d_dri_render`. aquamarine 0.16 needs
    none of the Omarchy 0.15.1 startup workarounds. Config Lua only
    (`/etc/vnc-hyprland/hyprland.lua`, home's `~/.config/hypr/hyprland.lua` wins);
    `hyprctl -i 0` from `d_exec -s` (no instance signature in the session's env).
- **GPU render node** (Wayland desktops only, opt-in): `d_dri_render=auto` (first Intel
  `0x8086`/AMD `0x1002` node, never NVIDIA `0x10de`: no Mesa driver) or
  `=/dev/dri/renderDNNN`; `d_run` adds `--device <node> --group-add keep-groups`. Never
  hard-code `renderD128` (NVIDIA on the DGX Spark), never pass `card*` or all of
  `/dev/dri`. `vnc-wayland` picks gles2 on an openable non-NVIDIA node, else pixman;
  mutter finds the node itself. Default stays CPU; `hyprland` needs it.
- **Architectures**: Ubuntu, Debian, Fedora, Chrome, OpenCode, Antigravity, Claude
  Desktop, and Codex build on amd64 and arm64 (`dpkg --print-architecture` / `uname -m`).
  Keep changes architecture-neutral; Arch is amd64-only.
- **Networking & ports**: Published on all interfaces by default (trusted LAN);
  `d_bind=127.0.0.1` in `.env` restricts `d_run` to localhost. Default `d_run_opts` is
  `("-d" "--cap-add=NET_RAW")`; debug `pasta` host-gateway flags are opt-in in `.env`.
  `label=disable` (not `:z`) on mounts. noVNC's port serves HTTP and HTTPS (websockify
  `--cert`/`--key`, no `--ssl-only`): `start.sh` uses `~/.config/vnc-desktop/novnc.{crt,key}`
  (copied by `d_run` from `d_novnc_cert`/`d_novnc_key`) or a self-signed
  `novnc-self.{crt,key}` made on first boot (`openssl` in every `vnc` stage). HTTPS is
  needed from other hosts for noVNC's Web Crypto (secure context), e.g. wayvnc's login.
- **Port & instance scheme** (N = 1..49): `<short_distro>-<short_target>-<VNC port>`
  (`u26`, `d13`, `f45`, `arch`; agents abbreviated `agy`/`agyide`/`oc`/`cl`/`cx`, e.g. `u26-lxqt-6901`,
  `u26-gnome-agy-7201`; nested prefixes the parent port chain: `7201-u26-gnome-cl-7401`).
  `d_target` accepts both long (`gnome-antigravity`) and abbreviated (`gnome-agy`,
  `gnome-agyide`, `lxqt-oc`, `gnome-cl`, `lxqt-cx`) forms; image tags keep the full name (`vnc-desktop-ubuntu:gnome-antigravity-2604`).
  VNC / noVNC bases: ubuntu 6900/6080, debian 6950/6130, devtools
  7000/6180, archlinux 7050/6230, opencode 7150/6330, antigravity 7200/6380, antigravity_IDE 7250/6430, fedora
  7350/6530, claude 7400/6580, codex 7500/6630 (7100/6280 reserved for omarchy). RDP: `d_rdp_ports0`
  (`gnomewl` 7450+N → 3389), published by `d_run` only with `d_rdp=1`, on `d_bind`. SSH (every distro and stage): VNC
  port + `d_ssh_offset` (1000, so 7900–8549) → 2222, only with `d_ssh=1`, on `d_bind`. Same distro/layer shares
  ports across targets; `d_run_new`, `d_screenshots`, and `d_test` check `_d_port_used`.
- **Nested podman**: `/etc/subuid`/`/etc/subgid` fit inside 0..65535 (`subgid` adds
  `<user>:0:1` so nested root can write shared apt cache `partial/`); `newuidmap`/`newgidmap`
  use file caps (not setuid); `nested.conf` sets `cgroups = "disabled"`, `utsns = "host"`,
  `events_logger = "file"`; `d_run` passes `/dev/fuse`, `/dev/net/tun`, `unmask=/proc/*`,
  `--pids-limit $d_pids_limit` (16384). No seccomp relaxation without asking.
- **Chrome automation**: DevTools port (`127.0.0.1:9222`) stays inside the instance (never
  published); requires non-default `--user-data-dir` (Chrome 136+).
- **No legacy compatibility needed**: prefer the clean scheme.

## Conventions
- `env.rc`: build podman commands as bash arrays, `echo` then run; quote expansions;
  functions needing an instance call `_d_need_instance`; keep `shellcheck` clean (0 warnings)
  and `tests/test_env.sh` passing.
- `start.sh` runs under `set -e`: keep first-boot blocks idempotent.
- **New stage/layer directories are self-contained**: a layer that needs runtime setup
  or `env.rc` changes keeps them in `container/<name>/`, not in the shared
  `container/start.sh` or the top-level `env.rc` functions:
  - `container/<name>/<name>-start.sh`, copied to `/usr/local/bin/` and set as the
    image's `CMD`: first strips ambient caps as `start.sh` does (re-exec through
    `setpriv --inh-caps=-all --ambient-caps=-all` when `CapAmb` isn't zero), then does
    the layer's idempotent per-boot setup in the home (never creating `~/.bashrc`, so
    `start.sh`'s first-boot `/etc/skel` seeding still runs), starts any extra daemons as
    background jobs (with their own restart loop: `start.sh` doesn't wait for them), and
    ends with `exec /usr/local/bin/start.sh "$@"`.
  - `container/<name>/env.rc`, sourced by one line at the end of the top-level `env.rc`
    (after `.env`, so give table entries `${…:-default}` values): extends the tables
    (`d_agents+=`, `d_agent_abbrs`/`d_agent_fulls`, `d_vnc_ports0[<name>]=`,
    `d_novnc_ports0[<name>]=`, `d_targets_<distro>+=`, `d_descs[<name>]=`) and adds
    its own helpers. To change a shared function, keep the original under another name
    and redefine it through `eval`, so shellcheck (which reads both files) sees only one
    definition and re-sourcing `env.rc` doesn't wrap twice:
    `if ! declare -f d_run | grep -q _d_run_<name>; then eval "$(declare -f d_run | sed '1s/^d_run /_d_run_<name>_orig /')"; eval 'd_run() { _d_run_<name>; }'; fi`.
    Use `local` copies of arrays such as `d_run_opts` in the wrapper, so the original sees
    them through bash's dynamic scope. Add the file (and the start script) to
    `.github/workflows/ci.yml`'s shellcheck list, and its `COPY` sources to `.containerignore`.
- Update `docs/README.md` (the guide; `README.md` too when the overview changes, and
  `AGENTS.md` / skills) for user-visible or structural changes.
- Commit only when asked, directly on `main` (no feature branches), and include a
  `Co-Authored-By` trailer identifying the agent/model (e.g.,
  `Co-Authored-By: Antigravity (Gemini 4 Neon) <noreply@google.com>`). **Never push.**
- Research branches (`research/*`) are snapshots of past investigations, not kept current:
  once their work is on `main`, later fixes go on `main` only.

## Gotchas
- **Open (pasta debug)**: with optional `d_run_opts` `--network=pasta:-T,5201,--map-gw`
  (put `-T` before `--map-gw` on podman 4.9), `iperf3` to parent 5201 wasn't working when
  tested (`-T 5201` maps container `127.0.0.1:5201` → host `127.0.0.1:5201`; `--map-gw`
  routes to the host's non-loopback gateway IP).  See `TODO.md`.
- `[ -s FILE ]` is always false on `/proc` files (size 0): read content instead.
- `localhost` may resolve to `::1` first; use `127.0.0.1` for IPv4 checks/connections.
- `pgrep NAME` matches only the first 15 chars; use `pgrep -f` for longer names.
- `sed` succeeds on zero matches: pair Containerfile `sed` edits with `grep -q` assertions.
- GSettings overrides only affect defaults; test on a fresh home.
- EAGAIN thread/process spawn errors (`tokio` panics, etc.) hit the outer cgroup
  `pids.max` (`d_pids_limit=16384`); nested containers share the parent's cgroup.
- `SHELL` isn't set by podman: `start.sh` exports it from passwd; `podman exec` lacks it.
- `--cap-add=NET_RAW` creates ambient caps for non-root, breaking `bwrap`/glycin/GTK icon
  loading: `start.sh` and `d_exec` strip ambient/inheritable caps with
  `setpriv --inh-caps=-all --ambient-caps=-all` (bounding set still allows `ping` file caps).
- `podman exec` puts `/usr/local/sbin` before `/usr/local/bin` on `PATH` (handled in
  `vnc-pkg` via self-elevation).
- `podman commit` defaults to OCI format (rejects `-m`; use `--pause=false` for cgroup-less
  nested podman).
- Never print `$VNC_PASSWORD` or `.env`.

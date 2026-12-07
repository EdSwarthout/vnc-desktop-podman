# Shared Homes & Unified ("All-in-One") Images Plan

## 1. Overview

Currently, `vnc-desktop-podman` isolates both **homes** and **images** along `[distro] × [desktop] × [agent]`:
- Each `(distro, target, N)` tuple gets its own directory `$d_dir/<short_distro>-<short_target>-<port>` (e.g. `u26-lxqt-6901`, `u26-gnome-agy-7201`).
- Each desktop (`xfce`, `lxqt`, `gnome`, `kde`, …) and agent desktop (`gnome-antigravity`, `gnome-claude`, `lxqt-opencode`, …) is a distinct container image (`vnc-desktop-<distro>:<target>[-<ver>]`).
- **Agent CLI installers** (`install_claude`, `install_agy`, `install_opencode`, `install_codex`, `install_grok`, `install_t3code`) are **already unified** in every distro's `browser` stage and install into `~/.local/bin` / `$HOME`, persisting across rebuilds.

This plan covers the next two major steps from `TODO.md`:
1. **Part A — Single Host Home for All:** Allowing one host home directory to be shared across Distro Desktops, Agent Desktops, and Agent CLIs (either **sequentially** when switching desktops/distros on the same projects/credentials, or **concurrently** across simultaneous containers).
2. **Part B — Single Image for All:** Providing unified "all-agents" and/or "all-desktops" images so users can pull/build **one** image and choose their desktop or agent app at runtime without rebuilding or pulling 10 separate images.

---

## 2. Part A: Single Host Home for All Desktops, Distros & Agents

### 2.1 What Already Works Today
- **Session Indirection (`xstartup` → `/usr/local/bin/vnc-session`):** Designed specifically so `$HOME/.config/tigervnc/xstartup` does not hardcode a desktop! Switching a home from `lxqt` to `xfce` to `gnome-antigravity` already launches the new image's desktop.
- **Agent CLI Installs:** Tools installed into `~/.local/bin`, `~/.claude`, `~/.codex`, `~/.config/opencode`, `~/Projects`, `~/.ssh`, and `~/.gitconfig` already work across images (provided CPU arch `amd64`/`arm64` and glibc baseline match).
- **Dynamic Prompt (`$D_NAME`):** `start.sh` sets `PS1` from `$D_NAME` when `$D_NAME != $HOSTNAME`.

### 2.2 Critical Collisions Discovered in Audit (and How to Fix Them)

#### Bug 1: `start.sh` VNC → Wayland / `gnomewl` Password Bootstrap Skip
- **Finding:** In [container/start.sh](../../container/start.sh#L80-L98), `passwd.plain` (required by `wayvnc` on `labwc`/`hyprland`) and `~/.config/vnc-desktop/rdp-pass` (required by `gnomewl` for `d_rdp` and consistent RDP auth) are **only** written inside `if [ ! -s "$vncdir/passwd" ]; then`!
- **Impact:** If a shared home boots **first** on an X11 desktop (`gnome`, `lxqt`, etc.), `passwd` is created and `passwd.init` is deleted. When that same home later boots on `labwc` or `gnomewl`, `[ ! -s "$vncdir/passwd" ]` is false—so `passwd.plain` (full >8-char password) and `rdp-pass` are never written!
- **Fix:**
  - In `env.rc`'s `_d_vnc_password`, if `VNC_PASSWORD` is set and the target needs `passwd.plain` (`d_wayland_desktops`) or `rdp-pass` (`gnomewl`) and that file is missing in `$d_home`, write `passwd.init` again so `start.sh` refreshes the missing credential file and deletes `passwd.init`.
  - In `start.sh`, decouple `passwd.plain` and `rdp-pass` creation from `[ ! -s "$vncdir/passwd" ]`: whenever `passwd.init` is present (or `passwd` exists and can be 8-char fallback-decoded when offline), populate any missing `passwd.plain` / `rdp-pass`, then `rm -f "$vncdir/passwd.init"`.

#### Collision 2: Concurrent Containers Sharing One Home (`~/.Xauthority`, PID/Lock files)
- **Finding:** When **two** containers mount the same `$d_home` at the same time, both run `Xtigervnc :1` and write X11 cookies for `:1` into `~/.Xauthority` (and Wayland/session logs into fixed paths). Because each container has a different hostname (`u26-lxqt-6901` vs `u26-gnome-agy-7201`), Xauthority entries keyed by `<hostname>/unix:1` mostly coexist **except** in nested mode (`utsns = "host"`), where both share the parent's hostname and overwrite `unix:1`'s MIT-MAGIC-COOKIE-1, breaking X11 clients in the first container!
- **Fix:** Set `export XAUTHORITY="/tmp/.Xauthority"` in `container/vncserver-wrapper` before starting `Xtigervnc` and `xstartup` (`/tmp` is already a per-container `--tmpfs=/tmp` in `_d_run_args`!). Update `_d_session_sh` / `d_exec -s` (which already forwards `XAUTHORITY` from `/proc/$p/environ`!) so `d_exec -s` picks it up seamlessly.

#### Collision 3: Nested Podman Storage (`~/.local/share/containers/storage`)
- **Finding 3a (Cross-distro CNI vs Netavark):** Documented in [TODO.md](../../TODO.md#L6-L36): NGC images (Ubuntu 24.04, Podman 4.9) write `cni` into `~/.local/share/containers/storage/defaultNetworkBackend`, whereas Ubuntu 26.04 / Fedora 45 / Arch (Podman 5) only have `netavark` and fail if `defaultNetworkBackend` says `cni` (and vice versa)!
- **Finding 3b (Concurrent Lock & Sub-UID Shifts):** Two running containers cannot mount the same BoltDB/SQLite overlay graphroot simultaneously without corrupting Podman's database.
- **Fix:** Configure nested Podman storage per-instance (or per-network-backend/distro) when using a shared home!
  - Via `CONTAINERS_STORAGE_CONF` (or `~/.config/containers/storage.conf` / runtime `/tmp/containers-storage.conf` generated by `start.sh` when `D_SHARED_HOME=1` is set): set `graphroot = "/home/$USER/.local/share/containers/storage-$D_NAME"` (or `storage-podman4` vs `storage-podman5` in sequential mode) and `runroot = "/tmp/containers-user-$UID"`.

#### Collision 4: Chrome & Electron GUI App `SingletonLock` (Concurrent Mode)
- **Finding:** Chromium (`~/.config/google-chrome`), Antigravity (`~/.config/Antigravity`), Claude (`~/.config/Claude`), OpenCode (`~/.config/ai.opencode.desktop`), ChatGPT/Codex, and Cursor create a `SingletonLock` symlink (`<hostname>-<pid>`) in their profile directory.
  - **Sequential mode (1 container at a time on the shared home):** Works **out of the box**! All logins, sessions, extensions, and history carry seamlessly across desktops and distros! (Caveat: moving backwards from a newer Chrome/Electron on Ubuntu 26.04 to an older one could hit a newer SQLite profile schema, though Chrome Stable in `browser` is always `google-chrome-stable_current` across Ubuntu 26.04, Ubuntu 24.04 NGC, Debian 13, and Fedora 45!)
  - **Concurrent mode (2+ containers running at once on the shared home):** Launching Chrome in container B while Chrome runs in container A hits `The profile appears to be in use by another Google Chrome process on another computer (<hostname>)`.
- **Fix:**
  - Support two explicit shared-home modes:
    1. **Sequential Shared Home (Default / Recommended for 1 active desktop at a time):** Full profile sharing; `d_run` warns if another *running* container already mounts the same `$d_home` (unless `d_shared_concurrent=1`).
    2. **Concurrent Shared Home (`d_shared_concurrent=1`):** `d_run` passes `-e VNC_SHARED_CONCURRENT=1`, and the `/usr/local/bin/google-chrome-stable` (and Electron agent wrappers) append `--user-data-dir="$HOME/.config/<app>-$D_NAME"` (or users keep `$HOME` separate and bind-mount a shared `~/Projects` + `~/.agents` + `~/.ssh` workspace directory!).

#### Collision 5: Desktop Environment Config Cross-Talk (`~/.config/dconf/user`, Qt5 vs Qt6)
- **Finding:**
  - `dconf` (`~/.config/dconf/user`) is a single binary database shared by GNOME Shell 48 (Debian), GNOME Shell 50 (`gnomewl`), GNOME Flashback (`gnome`), MATE (`org.mate.*`), and Cinnamon (`org.cinnamon.*`). Separate schema prefixes (`org.mate`, `org.cinnamon`, `org.gnome.gnome-panel`, `org.gnome.shell`) mostly do **not** collide, except `org.gnome.desktop.interface` (GTK theme/icon theme, e.g. Breeze vs Yaru vs Adwaita).
  - LXQt 1.4 (Qt5 on NGC Ubuntu 24.04) vs LXQt 2.x (Qt6 on Ubuntu 26.04 / Fedora 45) both read `~/.config/lxqt/`. Going 1.4 → 2.x auto-migrates; going 2.x → 1.4 may ignore new keys.
  - glibc ABI in `$HOME` venvs / binaries: a Python `uv` venv or native Node addon compiled on Ubuntu 26.04 (glibc 2.42+) will fail with `GLIBC_2.xx not found` inside NGC Ubuntu 24.04 (glibc 2.39) or Debian 13 (glibc 2.41). (`uv` managed Python downloads standalone `python-build-standalone` binaries, or separate `.venv-u26` / `.venv-nvpt` per project avoids this.)

### 2.3 Proposed `env.rc` Interface for Shared Homes
Implemented cleanly in `env.rc` (or self-contained `container/shared-home/env.rc`):
- `d_home_name=<name>` (e.g. `d_home_name=main` in `.env` or per command): sets `d_home=${d_homes0[$d_distro]:-$d_dir}/home-$d_home_name` instead of `$d_dir/$d_name`!
  - Example workflow:
    ```bash
    # Boot Ubuntu GNOME Antigravity on shared home "work"
    d_home_name=work d_target=gnome-agy d_select 1; d_home_name=work d_target=gnome-agy d_run
    # Later, boot NVIDIA PyTorch GNOME Antigravity on the exact same "work" home!
    d_home_name=work d_distro=nvpt d_target=gnome-agy d_select 1; d_home_name=work d_distro=nvpt d_target=gnome-agy d_run
    ```
- `d_rm` safety guard: **Never** auto-delete a named shared home (`home-*`) during `d_rm` of a single container unless `--delete-shared-home` is explicitly passed or no other container references it!
- Alternative light option also supported: `d_workspace=/path/to/shared` mounting `/home/$d_user/Shared` (or `~/Projects`) into every container while keeping GUI desktop dotfiles (`~/.config`) per-instance!

---

## 3. Part B: Single Image for All

### 3.1 Tier 1: Single Image for All Agent CLI Installs — **DONE**
- Every `browser` stage (and every desktop/agent desktop above it) already includes `/usr/local/bin/install_{claude,agy,opencode,codex,grok,t3code}` plus `gh`, `git`, `nodejs`/`npm` (on non-NGC), `python3`, and `/opt/uv/bin/uv`.

### 3.2 Tier 2: Single Image for All Agent Desktops (`<desktop>-agents`, e.g. `gnome-agents`, `lxqt-agents`)
Build a self-contained layer `container/agents/` (`d_target=gnome-agents` / `gnome-all` or `lxqt-agents`) on top of `<desktop>` (`gnome` or `lxqt`) that bundles **all GUI Agent apps + SDKs** in one image:
1. **Included GUI Apps:**
   - **Google Antigravity** (`/opt/Antigravity`, `/usr/local/bin/antigravity`)
   - **OpenCode Desktop** (`/opt/OpenCode`, `/usr/local/bin/ai.opencode`, `opencode` CLI)
   - **Claude Desktop** (`claude-desktop` + `gnome-keyring` passwordless keyring seed, on `deb` distros)
   - **ChatGPT / Codex Desktop** (`/usr/local/bin/chatgpt` Electron wrapper)
   - **Cursor / Grok** (`cursor` Electron wrapper)
2. **Unified Python SDK `/opt/venv`:**
   - Install both `google-antigravity` and `xai-sdk` (plus `openai`, `anthropic`, `mcp`) into `/opt/venv` via `/opt/uv/bin/uv` (with `--system-site-packages -c /etc/pip/constraint.txt` on NGC stages `nvpt`/`nvjax`/`nvcdl`!).
3. **Estimated Size & Port Allocation:**
   - Five Electron apps add ~2.2–2.8 GB uncompressed (~850 MB–1.1 GB compressed GHCR pull). Still much smaller and faster than pulling 5 separate full OS+Chrome+GNOME images (5 × 1.8 GB = 9 GB)!
   - Port block in `container/agents/env.rc`: e.g. VNC `7750+N`, noVNC `6880+N`, short abbr `ags` (`u26-gnome-ags-7751`).

### 3.3 Tier 3: Single Image for All Distro Desktops (+ All Agents): `omni` / `all` Target
Can one Ubuntu image (`vnc-desktop-ubuntu:omni-2604`) contain **every** desktop (`xfce`, `lxqt`, `gnome` Flashback, `kde`, `mate`, `cinnamon`, `labwc`, `gnomewl`) AND all Agent Desktops, selectable at `d_run` time? **Yes—with three specific architectural adjustments:**

1. **Per-Desktop Session Scripts (`/usr/local/bin/vnc-sessions/<desktop>`):**
   - Today each desktop Containerfile overwrites `/usr/local/bin/vnc-session`.
   - In an `omni` image (or refactored desktop stages), each desktop writes `/usr/local/bin/vnc-session.<desktop>` (`vnc-session.lxqt`, `vnc-session.gnome`, `vnc-session.kde`, `vnc-session.labwc`, `vnc-session.gnomewl`, …), and `/usr/local/bin/vnc-session` is a 10-line dispatcher reading `${VNC_DESKTOP:-$(cat ~/.config/vnc-desktop/desktop 2>/dev/null || echo gnome)}`.

2. **Dynamic Display Server Dispatch in `start.sh` (Fixing the `vnc-wayland` Hardcode):**
   - **Finding:** [container/start.sh](../../container/start.sh#L123) currently checks:
     ```bash
     if [ -x /usr/local/bin/vnc-wayland ]; then
         vnc="vnc-wayland"; vnc-wayland &
     else
         vnc="vncserver"; vncserver :1 ... &
     fi
     ```
     If `labwc` (`vnc-wayland`) is installed in the same image as X11 desktops, `start.sh` would **always** boot `vnc-wayland`!
   - **Fix:** Dispatch on `$VNC_DESKTOP` (`labwc` / `hyprland` → `vnc-wayland`; everything else, including `gnomewl` and all X11 desktops → `vncserver :1`)! Also `d_vnc` in `env.rc` checks the selected `d_desktop` / `VNC_DESKTOP` to pick RA2 user/pass auth (`labwc`) vs `VncAuth` (`Xvnc`).

3. **Preventing Autostart & Polkit/D-Bus Service Clashes Across Co-Installed DEs:**
   - When XFCE, KDE, GNOME, MATE, and Cinnamon are installed in the same rootfs, `/etc/xdg/autostart/*.desktop` files without `OnlyShowIn=` will autostart in **every** desktop (e.g., KDE's `kaccess`/`baloo`, XFCE's `xfce4-notifyd`, multiple notification daemons fighting over `org.freedesktop.Notifications` on D-Bus!).
   - **Mitigation in `omni` Containerfile:**
     - Audit `/etc/xdg/autostart/*.desktop` and `/usr/share/dbus-1/services/*.service` at build time: ensure DE-specific autostart entries have `OnlyShowIn=` set, disable Baloo/akonadi/polkit agents, and pick a deterministic notification service per `XDG_CURRENT_DESKTOP` (or `dunst`/DE-native).
     - Keep GSettings overrides scoped with `:GNOME-Flashback` where Flashback-specific (already done in `container/gnome/Containerfile` line 61: `[org.gnome.gnome-panel.general:GNOME-Flashback]`!).
   - **Tradeoff Note:** Installing KDE Plasma + GNOME Shell + Cinnamon + MATE + XFCE + LXQt + 5 Electron agents produces a ~7–9 GB uncompressed image. Therefore, offering **two** unified tiers gives the best UX:
     - **`gnome-agents` / `lxqt-agents`** (~3.5–4.5 GB): 1 desktop + all 5 AI Agent GUIs + all CLIs (fast pull, zero DE conflict, ideal for daily AI coding).
     - **`omni` (`all-desktops` + `all-agents`)** (~8 GB, opt-in local build or flagship showcase image): switch desktops live via `d_desktop=kde d_run` or an in-desktop **"Switch Desktop (Restart Session)"** menu app that writes `~/.config/vnc-desktop/desktop` and logs out (with `--restart=always` or `d_run`)!

---

## 4. Phased Implementation Roadmap

1. **Phase 1 — Shared Home Foundation (Low Risk, High Immediate Value):**
   - Move `XAUTHORITY` to `/tmp/.Xauthority` in `vncserver-wrapper`.
   - Fix `start.sh` & `_d_vnc_password` so `passwd.plain` and `rdp-pass` are generated even when `passwd` already exists from an earlier X11 boot.
   - Add `d_home_name=<name>` (and optional `d_workspace=<path>`) + `d_rm` protection for shared homes + concurrent-mount check + per-instance/per-backend nested Podman `graphroot` option.
   - Add unit tests in `tests/test_env.sh` and an integration test booting `lxqt` → `gnome` → `labwc` sequentially on one shared home.
2. **Phase 2 — Unified All-Agents Image (`container/agents/`):**
   - Create self-contained `container/agents/{Containerfile,env.rc,README.md}` building `gnome-agents` and `lxqt-agents` (Ubuntu 26.04 + NGC `nvpt`/`nvjax`/`nvcdl` where packages support `arm64`/`amd64`).
3. **Phase 3 — Multi-Desktop `omni` Image (`container/omni/`):**
   - Refactor `start.sh` `vnc-wayland` selection to check `VNC_DESKTOP`, add `/usr/local/bin/vnc-session.<de>` dispatcher, sanitize `/etc/xdg/autostart` + D-Bus notification services, and wire `d_desktop=<de>` into `container/omni/env.rc`.

# Shared Homes & Unified ("All-in-One") Images Plan

> **Design Status:** Part A (Shared Homes, Wave 1A) & Part B.2 (`$HOME` GUI Installers, Wave 2B) **Implemented**; Part B.1 (Unified `desktops` target, Wave 3A) **Postponed** (when resumed, Ubuntu `desktops` is scoped to the `lxqt` + `gnome` X11 subset; all Wayland activity postponed).
> - **Shared Homes:** **Strictly sequential full-home sharing** (`d_run` refuses to start a second container on an already-mounted running home; Chrome/Electron profiles are never split). Selected via `d_home_name=<name>` (`$d_dir/home-<name>`) or `d_home_dir=<path>` (explicit path, including nested container homes). Protected in `d_rm`. Nested Podman storage is separated **only** across incompatible network backends (Podman 4 `cni` vs. Podman 5 `netavark`).
> - **Unified Images:**
>   1. **Multi-Desktop Image (`d_target=desktops` per distro):** Bundles all of a distro's X11 + non-GPU Wayland desktops into a single image, selected via `d_desktop=<de>` at `d_run` time and persisted in `~/.config/vnc-desktop/desktop` via an in-desktop **"Switch Desktop"** launcher.
>   2. **GUI Agent Apps via Runtime `$HOME` Installers (`install_*_desktop`):** Keep unified desktop images lean by providing runtime installers in `container/cli-installers/` that install GUI agent apps into `~/.local/` (persisting across rebuilds and shared homes!), rather than baking all 5 Electron apps (~2.5 GB) into one image. (Existing single-agent `<desktop>-<agent>` images remain unchanged.)

---

## 1. Part A: Single Host Home for All Desktops, Distros & Agents

### 1.1 How Sequential Full-Home Sharing Works
- One host directory holds the user's complete `$HOME` (`~/Projects`, `~/.ssh`, `~/.gitconfig`, `~/.local/bin` CLIs, `~/.local/opt` GUI apps, Chrome profile, and coding-agent credentials/sessions).
- **Strictly Sequential Active Lock:**
  - Only **one running container** may mount a given `$d_home` at a time.
  - Before starting, `d_run` (and `d_run_cmd` when requested, though `d_exec` should be preferred while an instance is up) checks running containers:
    1. Top-level containers (`podman ps -q` → inspect destination `/home/$d_user` source path, normalized with `realpath`).
    2. Nested cross-level check: if `$d_home` lies under a running parent container's `$parent_home/Containers/<nested>`, `d_run` also checks `podman exec <parent> podman ps` to ensure that nested container isn't currently running inside the parent (and vice versa inside a container!).
  - If mounted by a running container `<other>`, `d_run` refuses cleanly:
    `d_run: home $d_home is currently in use by running container <other> (stop it first: podman stop <other>)`.
  - Because sharing is strictly sequential, **Chrome and Electron GUI profiles (`~/.config/google-chrome`, `~/.config/Antigravity`, `~/.config/Claude`, `~/.config/ai.opencode.desktop`, `~/.config/Cursor`) work unmodified** across desktops and distros without `SingletonLock` conflicts or profile splitting!

### 1.2 `env.rc` Configuration & `d_rm` Protection
1. **Selecting a Home (`_d_names` in `env.rc`):**
   - **Default (unset):** Per-instance home `${d_homes0[$d_distro]:-$d_dir}/$d_name` (nested: `$d_dir/$d_name`), unchanged.
   - **`d_home_name=<name>`** (in `.env` or per command, validated against `^[A-Za-z0-9._-]+$`):
     Sets `d_home=${d_homes0[$d_distro]:-$d_dir}/home-$d_home_name` (nested: `$d_dir/home-$d_home_name`).
     ```bash
     # Work in Ubuntu GNOME, then switch to NVIDIA PyTorch LXQt on the exact same home:
     d_home_name=work d_target=gnome d_select 1; d_home_name=work d_target=gnome d_run
     podman stop u26-gnome-6901
     d_home_name=work d_distro=nvpt d_target=lxqt d_select 1; d_home_name=work d_distro=nvpt d_target=lxqt d_run
     ```
   - **`d_home_dir=<path>`** (explicit directory path; `d_home_dir` takes precedence over `d_home_name`):
     Sets `d_home=$(realpath -m "$d_home_dir")`. Directly enables booting a top-level container on a nested container's home directory (`d_home_dir=$d_dir/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901 d_run`; see [04-podman-nested-and-desktop.md](04-podman-nested-and-desktop.md)).
2. **`d_rm` Protection for Non-Default Homes:**
   - When `d_home` differs from the instance's own default `${d_homes0[$d_distro]:-$d_dir}/$d_name` (i.e. `d_home_name` or `d_home_dir` is active, or the container was created with a shared home), `d_rm` removes **only the container (and its committed image)** and prints:
     `d_rm: keeping shared/custom home $d_home (pass --rm-home to delete it)`.
   -Even with `--rm-home`, `d_rm` refuses if any other existing container still mounts `$d_home`.

### 1.3 Runtime Fixes Required for Seamless Cross-Desktop / Cross-Distro Homes

1. **Fix `start.sh` Password Bootstrap When Switching X11 → Wayland (`labwc`/`hyprland`) or `gnomewl`:**
   - **Bug found in audit:** In [../../container/start.sh](../../container/start.sh#L80-L98), `passwd.plain` (`wayvnc`) and `~/.config/vnc-desktop/rdp-pass` (`gnomewl`) are only created inside `if [ ! -s "$vncdir/passwd" ]; then`. A home initialized on an X11 desktop already has `passwd`, so booting it later on `labwc` or `gnomewl` skipped creating `passwd.plain` and `rdp-pass`!
   - **Fix:**
     - In `_d_vnc_password` (`env.rc`), if `VNC_PASSWORD` is available and the target needs `passwd.plain` (`labwc`, `hyprland`, or `desktops` with `d_desktop=labwc`) or `rdp-pass` (`gnomewl`, or `desktops` with `d_desktop=gnomewl`) and that file is missing in `$d_home`, write mode-600 `passwd.init`.
     - In `start.sh`, whenever `passwd.init` exists, populate any missing `passwd`, `passwd.plain` (if `vnc-wayland` exists), and `rdp-pass` (if `gnome-remote-desktop-daemon` exists), then delete `passwd.init`. If `passwd.init` is absent on an already-initialized home (e.g. `podman start` or nested without `VNC_PASSWORD`), fallback-decode the 8-char `passwd` into `passwd.plain` / `rdp-pass` when needed.

2. **Move `XAUTHORITY` to Per-Container `/tmp/.Xauthority` (`container/vncserver-wrapper`):**
   - Keep ephemeral X11 auth cookies in `--tmpfs=/tmp` (`export XAUTHORITY=/tmp/.Xauthority`) instead of `~/.Xauthority` so stale hostname cookies never accumulate in shared homes (and `d_exec -s` already reads `XAUTHORITY` from `/proc/$p/environ`).

3. **Backend-Scoped Nested Podman Storage (Podman 4 `cni` vs. Podman 5 `netavark`):**
   - As documented in [../../TODO.md](../../TODO.md#L6-L36), NGC Ubuntu 24.04 (Podman 4.9, CNI-only) and Ubuntu 26.04 / Debian 13 / Fedora 45 / Arch (Podman 5, Netavark-only) fail if they share `~/.local/share/containers/storage/defaultNetworkBackend`.
   - **Fix in `start.sh` (and interactive profile `/etc/profile.d/` / `.bashrc` snippet):**
     - Detect whether the image's Podman uses CNI (no `netavark` binary, e.g. Podman 4 on Ubuntu 24.04 NGC):
       - **Netavark images (Podman 5 — all standard distros):** Keep default `~/.local/share/containers/storage` (so Ubuntu 26.04, Debian 13, Fedora 45, and Arch share one nested storage seamlessly!).
       - **CNI-only images (Podman 4 — NGC 24.04):** Ships `/etc/containers/storage.conf` pointing `graphroot` to `$HOME/.local/share/containers/storage-cni` and `runroot` to `/tmp/containers-user-$UID`! Once NGC rebases onto Ubuntu 26.04 (Podman 5), it automatically joins the standard storage.

---

## 2. Part B: Single Image for All (`d_target=desktops` + `$HOME` GUI Agent Installers)

### 2.1 Multi-Desktop Target (`d_target=desktops` per Distro)

Create a self-contained layer `container/desktops/{Containerfile,env.rc,vnc-switch-desktop,README.md}` building `vnc-desktop-<distro>:desktops[-<ver>]` on top of `browser`:

| Distro | Bundled Desktops in `desktops` Target | Default `d_desktop` |
|---|---|---|
| **`ubuntu`** (26.04) | `lxqt`, `xfce`, `gnome` (Flashback), `kde`, `mate`, `cinnamon`, `labwc` (Wayland), `gnomewl` (Wayland) | `gnome` |
| **`fedora`** (45) | `lxqt`, `xfce` | `lxqt` |
| **`archlinux`** | `openbox`, `labwc` (Wayland) *(excludes GPU-only `hyprland`)* | `openbox` |
| **`nvpt`, `nvjax`, `nvcdl`** | `lxqt`, `gnome` (Flashback) | `gnome` |
| **`debian`** (13) | *(Already has 1 desktop `gnome`; `desktops` can alias `gnome` for uniform CLI/Dashboard UX)* | `gnome` |

#### Key Implementation Mechanics for `container/desktops/`

1. **Named Session Launchers (`/usr/local/bin/vnc-session.<de>`):**
   - Each co-installed desktop registers `/usr/local/bin/vnc-session.<de>` (`vnc-session.gnome`, `vnc-session.lxqt`, `vnc-session.kde`, `vnc-session.labwc`, `vnc-session.gnomewl`, …).
   - `/usr/local/bin/vnc-session` resolves the active desktop in priority order:
     1. `$VNC_DESKTOP` environment variable (passed by `d_desktop=<de> d_run`), if non-empty;
     2. `~/.config/vnc-desktop/desktop` file in `$HOME` (written by the in-desktop switcher);
     3. Distro default (`gnome` on Ubuntu/Debian/NGC, `lxqt` on Fedora, `openbox` on Arch).
   - Validates that `/usr/local/bin/vnc-session.$de` exists (falling back to the distro default with a log warning if a shared home's `~/.config/vnc-desktop/desktop` names `kde` when booted on Fedora where only `lxqt` and `xfce` exist!).

2. **Dynamic Display Server Dispatch in `start.sh` (Wayland vs. X11):**
   - Update [../../container/start.sh](../../container/start.sh#L123): instead of running `vnc-wayland` unconditionally whenever `/usr/local/bin/vnc-wayland` exists, resolve the active desktop first and run `vnc-wayland` **only** when the active desktop is a `wayvnc` compositor (`labwc` or `hyprland`); otherwise run `vncserver :1` (used by all X11 desktops and `gnomewl`)!
   - Matching host-side `d_vnc` & `d_rdp` in `container/desktops/env.rc`:
     - When `d_target=desktops`, inspect the effective desktop (`$d_desktop`, else `$d_home/.config/vnc-desktop/desktop`, else distro default) so `d_vnc` automatically uses `wayvnc` RA2 user+password login when `labwc` is active and standard `VncAuth` `-passwd` otherwise, and `d_rdp=1` publishes RDP `7450+N` when `gnomewl` is active!

3. **Co-Installation Hygiene (Preventing Cross-DE Autostart & D-Bus Collisions):**
   - Scope `/etc/xdg/autostart/*.desktop` entries so DE-specific daemons (`baloo_file`, `kaccess`, `xfce4-notifyd`, polkit agents, screen lockers) carry `OnlyShowIn=` (or are removed where unneeded in containers) and never launch inside other desktops.
   - Ensure D-Bus `org.freedesktop.Notifications` doesn't race across multiple installed notification `.service` files (remove generic D-Bus autostart activation where the DE's own session starts its notification daemon, or route via a thin `XDG_CURRENT_DESKTOP` wrapper).
   - Verify `tests/lock.sh` and `tests/screenshot.sh` pass across **every** `d_desktop=<de>` inside the single `desktops` image!

4. **In-Desktop "Switch Desktop" Launcher (`vnc-switch-desktop`):**
   - Install `/usr/local/bin/vnc-switch-desktop` + `/usr/share/applications/vnc-switch-desktop.desktop` (*System → Switch Desktop Environment*):
     - Lists the desktops installed in the current image (`/usr/local/bin/vnc-session.*`), using `zenity` / `kdialog` / terminal selector.
     - Writes the chosen `<de>` to `~/.config/vnc-desktop/desktop`.
     - Offers to **Switch Now** (restarts the display session inside `start.sh` when `VNC_DESKTOP` wasn't pinned on the command line—by letting `start.sh` loop when `~/.config/vnc-desktop/restart-session` is touched, so switching from `gnome` → `kde` or `lxqt` → `labwc` happens live in 3 seconds **without stopping the container**!).

### 2.2 Runtime `$HOME` Installers for GUI Agent Apps (`container/cli-installers/`)

Instead of bloating the unified `desktops` image with 5 Electron apps (~2.5 GB), extend `container/cli-installers/` (already in every `browser` and `desktops` image!) with architecture-neutral (`amd64` + `arm64`) `$HOME` GUI installers:

| Installer Script | Installed Location in `$HOME` | Launcher & Wrapper |
|---|---|---|
| `install_antigravity_desktop` | `~/.local/opt/Antigravity` + `~/.local/opt/agy-venv` (`uv`) | `~/.local/bin/antigravity` (`--no-sandbox --password-store=basic`) + `~/.local/share/applications/antigravity.desktop` |
| `install_opencode_desktop` | `~/.local/opt/OpenCode` (extracted from upstream `.deb`/`.rpm`/archive without root, or `vnc-pkg` fallback) | `~/.local/bin/ai.opencode` + `opencode` symlink + `.desktop` |
| `install_claude_desktop` | `~/.local/opt/claude-desktop` (or `vnc-pkg` Anthropic repo on Debian/Ubuntu + passwordless keyring seed) | `~/.local/bin/claude-desktop` + `.desktop` |
| `install_codex_desktop` | `~/.local/opt/chatgpt` | `~/.local/bin/chatgpt` (`--no-sandbox --password-store=basic`) + `.desktop` |
| `install_cursor_desktop` | `~/.local/opt/cursor` + optional `xai-sdk` venv | `~/.local/bin/cursor` (`--no-sandbox --password-store=basic`) + `.desktop` |
| `install_podman_desktop` | `~/.local/opt/podman-desktop` (see [Plan 04](04-podman-nested-and-desktop.md)) | `~/.local/bin/podman-desktop` (auto-starts `vnc-podman-sock`) + `.desktop` |

**Why this pairs so cleanly with Shared Homes:**
- Run `install_antigravity_desktop` or `install_cursor_desktop` **once** inside your shared home (`d_home_name=work`), and the desktop icon + binary + login state immediately appear in **XFCE, LXQt, GNOME, KDE, MATE, Cinnamon, labwc, and gnomewl**, and persist across image rebuilds!
- Shared C/GTK/X11/NSS/alsa runtime libraries needed by Electron (`libnss3`, `libatk-bridge2.0-0`, `libgbm1`, `libasound2t64`, etc.) are already present in `browser` because Google Chrome Stable is installed in `browser`! Each installer runs an `ldd` check after extraction and prints an exact `vnc-pkg install ...` hint if any optional library is missing.

---

## 3. Phased Implementation Plan

1. **Phase 1 — Shared Homes (`env.rc`, `start.sh`, `vncserver-wrapper`):**
   - Add `d_home_name` & `d_home_dir`, active-mount sequential lock check (host + nested cross-check), and `d_rm` shared-home protection (`--rm-home`).
   - Move `XAUTHORITY` to `/tmp/.Xauthority`, fix `start.sh` `passwd.plain` / `rdp-pass` refresh on existing homes, and add Podman 4 (`storage-cni`) vs. Podman 5 (`storage`) separation.
   - Add unit tests in `tests/test_env.sh` and sequential multi-desktop boot verification.
2. **Phase 2 — `$HOME` GUI Agent Installers (`container/cli-installers/`):**
   - Implement `install_{antigravity,opencode,claude,codex,cursor,podman}_desktop` with `amd64`/`arm64` support, `ldd` checks, `--no-sandbox` wrappers, and `.desktop` entries.
3. **Phase 3 — Unified `desktops` Target (`container/desktops/`):**
   - Implement `/usr/local/bin/vnc-session.<de>`, `start.sh` dynamic Wayland/X11 + live session-switch restart loop (`~/.config/vnc-desktop/restart-session`), `vnc-switch-desktop`, autostart hygiene, and `container/desktops/env.rc` (`d_desktop=<de>`).
   - Run `d_test` across every desktop inside `vnc-desktop-<distro>:desktops`.

# X11 GNOME Desktop Session Save & Relaunch Plan

> **Status:** Layer A (graceful X11 shutdown in `container/vncserver-wrapper`) is implemented; Layers B–D (autostart, session snapshot/relaunch, host `env.rc` helpers) are postponed.

## Goal Description

When a `vnc-desktop-podman` container stops (`podman stop` or `d_run --replace`), [`container/vncserver-wrapper`](../../container/vncserver-wrapper) kills both `Xtigervnc` and `xstartup` simultaneously. GUI apps suffer an abrupt X11 disconnect before saving state (e.g., Chrome's *"didn't shut down correctly"* prompt), and restarting the container boots a blank desktop.

### Why Not CRIU, `podman pause`, or Native GNOME Session Save?

- **`podman checkpoint` (CRIU)**: Requires root (`CAP_CHECKPOINT_RESTORE`) and is incompatible with rootless Podman, X11 sockets, FUSE, GPU nodes, and nested containers.
- **`podman pause` / `unpause`**: Freezes live processes in RAM (useful as a quick `d_pause` / `d_unpause` helper), but does not survive host reboot, `podman stop`, `d_run --replace`, or image rebuilds.
- **Built-in X11 GNOME session save**: Does not exist in either GNOME target:
  - **Ubuntu `gnome` (GNOME Flashback)** — also the base for `gnome-antigravity`, `gnome-claude`, `gnome-opencode`, `gnome-codex`, `devtools`, and NVIDIA NGC `nvpt`/`nvjax`/`nvcdl` `gnome` — runs `metacity`, `gnome-flashback`, and `gnome-panel` directly without `gnome-session` (see [`container/gnome/Containerfile`](../../container/gnome/Containerfile#L45-L50)). It has no session manager and does not run `~/.config/autostart/*.desktop`.
  - **Debian `gnome` (GNOME 48 X11 Shell)** runs `gnome-session` (so `~/.config/autostart/*.desktop` works), but upstream GNOME removed XSMP `auto-save-session` years ago. Neither `gnome-terminal` nor `nautilus` restores previous windows on its own; only `gnome-panel`'s own layout persists via `~/.config/dconf/user`.

### Decided Scope

1. **All 4 layers**: graceful X11 shutdown, desktop-agnostic autostart, automatic window + terminal-CWD snapshot & relaunch (with best-effort geometry restore), and host `env.rc` helpers.
2. **Opt-out default**: enabled by default (`d_session_restore=1`); skip for one boot with `d_session_restore=0 d_run` or reset with `d_session_clear`.
3. **No `tmux`** persistence.
4. **X11 GNOME only for now**: wired into [`container/gnome/Containerfile`](../../container/gnome/Containerfile) (both `ubuntu` Flashback — cascading to all `gnome-<agent>`, `devtools`, and NVIDIA NGC `gnome` images — and `debian` GNOME 48 X11 Shell), while keeping `container/session/` self-contained so other X11 desktops can opt in later with a single `COPY` line.

---

## Architecture Overview

```mermaid
flowchart LR
    Stop["podman stop / d_stop\n(SIGTERM)"] --> Trap["vncserver-wrapper\nSIGTERM trap"]
    Trap --> OnStop["1. vnc-session-ctl on-stop\nSave ~/.config/vnc-desktop/session.json\n+ xdotool windowclose (wait ≤5s)"]
    OnStop --> KillX["2. Stop xstartup, then Xtigervnc"]

    Start["podman start / d_run"] --> Boot["start.sh → vncserver → xstartup"]
    Boot --> OnStart["vnc-session-ctl on-start (background)\nWait for GNOME WM/panel ready"]
    OnStart --> Auto["1. Run ~/.config/vnc-desktop/autostart\n(if executable)"]
    Auto --> Restore["2. vnc-session-ctl restore\n(unless VNC_SESSION_RESTORE=0)\nRelaunch apps + terminal CWDs + geometry"]
```

---

## Proposed Changes

### Layer A — Graceful X11 Shutdown & Startup Hook

#### Modify [`container/vncserver-wrapper`](../../container/vncserver-wrapper)

Currently `_kill_jobs` kills `Xtigervnc` (`$xpid`) and `xstartup` together on `TERM`/`INT`. Update `vncserver-wrapper` to:
1. Track `xpid` (X server) and `spid` (`xstartup` session) separately.
2. When `/usr/local/bin/vnc-session-ctl` is executable, launch it detached (double-forked subshell so it is re-parented to PID 1 and never confuses `_d_session_sh`'s `pgrep -P` lookup in [`env.rc`](../../env.rc)) to run `DISPLAY=$disp /usr/local/bin/vnc-session-ctl on-start`.
3. On `TERM`/`INT`, run `_graceful_stop`:
   - If `/usr/local/bin/vnc-session-ctl` is executable and `/tmp/.X11-unix/X$n` exists, run `DISPLAY=$disp /usr/local/bin/vnc-session-ctl on-stop || true` (saves `session.json`, sends `WM_DELETE_WINDOW` to user windows, and waits up to `VNC_STOP_GRACE` seconds — default `5` — for them to exit cleanly).
   - Kill `$spid` (the desktop session), wait briefly (up to 1s), then kill `$xpid` (`Xtigervnc`).

---

### Layer B & C — Self-Contained Session Manager (`container/session/`)

#### New `container/session/vnc-session-ctl`

A self-contained Python 3 executable (`/usr/local/bin/vnc-session-ctl`, using only stdlib + `xdotool`, both already present in every `vnc` image) implementing 5 subcommands:

1. **`save`** — Inspects visible X11 windows and writes `~/.config/vnc-desktop/session.json` atomically (`session.json.tmp` → `os.replace`):
   - Queries visible windows via `xdotool search --onlyvisible --name .`.
   - For each window ID, gathers `wm_class` (`xdotool getwindowclassname`), `pid` (`xdotool getwindowpid`), `geometry` (`x`, `y`, `width`, `height` via `xdotool getwindowgeometry --shell`), `/proc/<pid>/cmdline`, and `/proc/<pid>/cwd`.
   - **GNOME desktop shell skip list** (never saved/relaunched): `gnome-panel`, `metacity`, `gnome-flashback`, `gnome-shell`, `desktop-icons`, `xdg-desktop-portal*`, `gjs`, `notification-daemon`, `polkit-gnome-authentication-agent-1`, `nautilus-desktop`, `xfreerdp3`.
   - **Smart app normalizers**:
     - **Google Chrome / Chromium** (`Google-chrome`, `Chromium`): deduplicate to a single entry `["google-chrome", "--restore-last-session"]` (via `shutil.which`) so Chrome restores all its own windows, tabs, and positions natively.
     - **Agent / Electron apps** (`antigravity`, `claude`, `opencode`, `chatgpt`/`codex`, `code`): match by `wm_class` or executable path, deduplicate to one entry per app, and relaunch via the image's clean wrapper (`/usr/local/bin/antigravity`, `/usr/local/bin/ai.opencode`, etc.) rather than internal Electron flags.
     - **GNOME Terminal** (`Gnome-terminal` / `gnome-terminal-server`): inspect `gnome-terminal-server`'s direct child shell processes (`bash`/`zsh`/`sh`/`fish`) via `/proc/<child>/cwd` to save one `["gnome-terminal", "--working-directory", "<cwd>"]` entry per open terminal window.
     - **`xterm`** (`XTerm`): inspect child shell `/proc/<child>/cwd` and record `cwd` + `geometry`.
     - **Other GUI apps** (`nautilus`, `seahorse`, `featherpad`, `gedit`, etc.): store cleaned `argv`, `cwd`, `wm_class`, and `geometry`.
   - **Empty session handling**: if zero user windows are open during `on-stop`, record an empty list so intentionally closed apps are not resurrected on next boot.

2. **`on-stop`** — Called by `vncserver-wrapper` on `SIGTERM`:
   - If `VNC_SESSION_SAVE` is not `0` (default `1`), runs `save`.
   - Sends `xdotool windowclose <wid>` (`WM_DELETE_WINDOW`) to every non-desktop user window so Chrome, Antigravity, Claude, and editors flush state cleanly.
   - Polls up to `VNC_STOP_GRACE` seconds (default `5`) until all user windows have closed (exiting early as soon as they close).

3. **`on-start`** — Called detached by `vncserver-wrapper` after `xstartup` starts:
   - Waits up to 30s for the GNOME session process (`gnome-panel` or `gnome-shell`) to be up and have a live `DBUS_SESSION_BUS_ADDRESS` (read from `/proc/<session_pid>/environ`, the same mechanism `d_exec -s` uses).
   - If `~/.config/vnc-desktop/autostart` is executable, launches it detached with the session environment.
   - If `VNC_SESSION_RESTORE` is not `0` (default `1`) and `~/.config/vnc-desktop/session.json` exists, runs `restore`.

4. **`restore`** — Reads `~/.config/vnc-desktop/session.json`:
   - **Crash-loop guard**: writes `~/.cache/vnc-desktop/session-restore.last` with a timestamp; if the previous restore attempt was < 15s ago and the container restarted immediately, skips auto-restore and logs a warning to stderr (`podman logs`).
   - Launches each saved entry detached (`start_new_session=True`) with the live session environment (`DISPLAY`, `DBUS_SESSION_BUS_ADDRESS`, `XDG_*`, `SHELL`) and its saved `cwd` (falling back to `$HOME` if `cwd` no longer exists).
   - **Best-effort geometry restore**: for non-Chrome/non-Electron entries that have saved `geometry`, waits briefly (up to 6s) for a newly mapped window matching `wm_class` and applies `xdotool windowmove` + `xdotool windowsize`.

5. **`show` / `clear`**:
   - `show`: prints saved timestamp and a formatted table of saved apps, CWDs, and geometries.
   - `clear`: removes `~/.config/vnc-desktop/session.json` (leaves `~/.config/vnc-desktop/autostart` untouched).

---

### Layer D — Host `env.rc` Helpers & Packaging Wiring

#### New `container/session/env.rc`

Sourced at the end of top-level [`env.rc`](../../env.rc) (following the `self-contained-layer` pattern — safe to re-source twice without double-wrapping):
- `d_session_restore=${d_session_restore:-1}` — opt-out default; passed to `d_run` as `-e VNC_SESSION_RESTORE=$d_session_restore` via a `d_run` wrapper (and `d_session_save=${d_session_save:-1}` → `-e VNC_SESSION_SAVE=$d_session_save`).
- `d_stop [SECONDS]` — stops the selected instance cleanly with `podman stop -t "${1:-15}" "$d_name"` (gives 15s grace so `on-stop` never races podman's default 10s SIGKILL).
- `d_pause` / `d_unpause` — `podman pause "$d_name"` / `podman unpause "$d_name"` for instant in-RAM freeze without losing live processes.
- `d_session_save` — runs `d_exec -s vnc-session-ctl save` on the running instance (manual checkpoint).
- `d_session_show` — prints `$d_home/.config/vnc-desktop/session.json` directly on the host (works whether the container is running or stopped).
- `d_session_clear` — removes `$d_home/.config/vnc-desktop/session.json` so the next boot starts clean.

#### Other Repo Plumbing
- [`env.rc`](../../env.rc): source `$_d_rcdir/container/session/env.rc` at the end; set `d_session_restore=0 d_session_save=0` in `d_test` and `d_screenshots`.
- [`container/gnome/Containerfile`](../../container/gnome/Containerfile): `COPY --chmod=755 container/session/vnc-session-ctl /usr/local/bin/vnc-session-ctl` in stages `ubuntu` and `debian`.
- [`.containerignore`](../../.containerignore): add `!container/session/**`.
- [`tests/shellcheck.sh`](../../tests/shellcheck.sh): add `container/session/env.rc` to `bash_scripts`.
- [`docs/README.md`](../../docs/README.md) and [`.agents/skills/runtime-and-env/SKILL.md`](../../.agents/skills/runtime-and-env/SKILL.md): document session save/relaunch, `autostart`, `d_stop`, `d_pause`/`d_unpause`, and `d_session_*`.

---

## Verification Plan

### Automated Tests
1. `bash tests/shellcheck.sh` — 0 warnings.
2. `bash tests/doc_paths.sh` — 0 missing paths or links.
3. `bash tests/test_env.sh` — stubbed-podman unit tests for `d_stop`, `d_pause`, `d_unpause`, `d_session_save`, `d_session_show`, `d_session_clear`, `d_session_restore=0|1` in `d_run`, and re-sourcing `env.rc` twice.
4. `tests/test_session.py` — unit tests for `vnc-session-ctl` (skipping GNOME desktop windows, deduplicating Chrome & Electron apps, resolving `gnome-terminal-server` child shell CWDs, crash-loop guard).

### Nested Container End-to-End Verification
1. Build Ubuntu `vnc` → `browser` → `gnome` in nested podman (`d_distro=ubuntu d_target=gnome d_build`).
2. Start a nested `gnome` instance, open Chrome (with a URL), two `gnome-terminal` windows in different directories (e.g. `~` and `/tmp`), and `seahorse` (or `nautilus`).
3. Run `d_stop`, verify `d_session_show` lists Chrome, the two terminals with their CWDs, and the GUI app, and check `podman logs` to confirm graceful close before `Xtigervnc` exited.
4. Start the container again (`podman start "$d_name"` and `d_run`), verify Chrome relaunches without the crash-restore infobar, both `gnome-terminal` windows reopen in their saved directories, no duplicate `gnome-panel`/`metacity` processes are started, and `d_exec -s` still finds the session process cleanly.
5. Verify `d_session_restore=0 d_run` and `d_session_clear` both boot a clean desktop, and verify an executable `~/.config/vnc-desktop/autostart` runs on startup.

---

## App Notes

### Terminal Emacs (`emacs -nw`) Behavior on Shutdown

1. **Terminal window close (`WM_DELETE_WINDOW`)**:
   - **`xterm` / `qterminal` / `xfce4-terminal`**: closes the window and its PTY immediately, so the kernel sends **`SIGHUP`** to `emacs -nw` during the `VNC_STOP_GRACE` window.
   - **`gnome-terminal`**: by default prompts *"There is still a process running in this terminal. Close?"* on `WM_DELETE_WINDOW`, so it waits out the 5s `VNC_STOP_GRACE`; then when `xstartup` / `Xtigervnc` exits (still well before `podman stop`'s 10s `SIGKILL`), the terminal exits and sends **`SIGHUP`** to `emacs -nw`.
2. **How `emacs -nw` handles `SIGHUP` / `SIGTERM`**:
   - **Unsaved edits are auto-saved**: Emacs catches `SIGHUP`/`SIGTERM`, immediately flushes auto-save files (`#filename#`) for all modified buffers, cleans up `.#filename` lock files, and exits cleanly. On restart, `M-x recover-this-file` (or `M-x recover-session`) recovers edits right up to the stop.
   - **Real files aren't overwritten** (standard Emacs safety behavior).
   - **`kill-emacs-hook` does not run** on `SIGHUP`/`SIGTERM`, so hooks like `savehist`/`recentf`/`desktop-save` only flush on `C-x C-c` or periodic timers.
3. **Recommended setup for `emacs -nw`**:
   - In `~/.emacs.d/init.el`, enable `(desktop-save-mode 1)` so open buffers and point positions are periodically auto-saved (default `desktop-auto-save-timeout` is 30s) alongside `#filename#` auto-save recovery.
   - Running `emacs --daemon` + `emacsclient -t` keeps the daemon independent of the terminal window; it receives `SIGTERM` on container stop and flushes auto-save files cleanly.

# Keyboard & Desktop Hotkeys Plan

## 1. Problem Statement & Goals

Working inside a desktop over VNC, noVNC (browser), or RDP—and especially inside a **nested** VNC desktop inside an outer VNC desktop—suffers from three layers of keyboard friction:

1. **Transport / Client Interception:** The host OS window manager, web browser (for noVNC), TigerVNC `vncviewer`, or `xfreerdp3` bridge (`gnomewl`) intercepts system chords (`Alt+Tab`, `Super`, `Super+Space`, `Ctrl+W`, `Ctrl+Shift+T`, `Alt+F4`) before they ever reach the container's display server.
2. **Inconsistent Desktop Bindings:** `vnc-desktop-podman` supports 11 desktop environments across X11 (`xfce`, `lxqt`, `gnome` Flashback, Debian `gnome` Shell, `kde`, `mate`, `cinnamon`, `openbox`) and Wayland (`labwc`, `hyprland`, `gnomewl`), each with different default shortcuts (or none at all, as in minimal `openbox`/`labwc`).
3. **Outer vs. Nested Collision:** When running a nested desktop container inside a parent desktop container, pressing a hotkey triggers the **outer** container's window manager unless there is a clean grab toggle or distinct modifier chord.

### Goals
- Ensure system chords (`Alt+Tab`, `Super+Space`, `Super+Return`, workspace switches) reliably reach the container in `d_vnc`, `d_novnc`, and `d_rdp` / `gnomewl`.
- Establish a **small, predictable baseline hotkey set** across every desktop while keeping each DE's native feel.
- Keep screen-lock hotkeys (`Super+L`, `Ctrl+Alt+L`) strictly inert (`tests/lock.sh` invariant).
- Prevent outer-vs-nested hotkey collisions when testing or working in nested desktops.

---

## 2. Codebase & Protocol Findings

| Access Path | Current Implementation | Hotkey Behavior & Gap |
|---|---|---|
| **`d_vnc` (TigerVNC `vncviewer`)** | `vncviewer :PORT -Shared=1 -passwd ...` ([env.rc](../../env.rc)) | TigerVNC passes `PassSystemKeys=1` by default **only** when the viewer window has keyboard grab / fullscreen (`FullScreenSystemKeys=1`), or when `F8` → *Pass special keys directly to server* is active. On Wayland hosts (GNOME/KDE), the host compositor eats `Super` and `Alt+Tab` unless `vncviewer` requests Xwayland/Wayland shortcuts-inhibit. |
| **`d_novnc` (Browser WebSockets)** | `http(s)://.../vnc.html` via `websockify` ([container/start.sh](../../container/start.sh)) | Normal browser tabs **cannot** intercept `Ctrl+W`, `Ctrl+N`, `Ctrl+T`, or OS-level `Alt+Tab` / `Super+Space`. However, Chromium/Chrome in **Fullscreen mode** over a **secure context** (`127.0.0.1` or `https://`) supports the W3C **Keyboard Lock API** (`navigator.keyboard.lock()`), which noVNC uses when entering noVNC's fullscreen button! Outside fullscreen, users must rely on noVNC's expandable left control bar (*Extra Keys*: `Super/Win`, `Alt`, `Tab`, `Ctrl+Alt+Del`). |
| **`gnomewl` RDP-in-VNC bridge** | Xvnc `:1` running fullscreen `xfreerdp3` → `gnome-remote-desktop` ([container/gnomewl/](../../container/gnomewl)) | Tracked in [TODO.md](../../TODO.md): `Super+Space` and multi-key chords through noVNC → Xvnc → `xfreerdp3` → `gnome-remote-desktop` → `gnome-shell` can lose modifier state or keyboard layout unless `xfreerdp3` runs with `+grab-keyboard` and explicit `/kbd:layout:...` matching Xvnc. |
| **Wayland `labwc` / `hyprland`** | `wayvnc` on headless wlroots ([container/vnc-wayland](../../container/vnc-wayland)) | Real RFB key events trigger compositor binds properly (`Super+Return`, `Super+Shift+E`), whereas synthetic `wtype` does not trigger Hyprland binds (documented in `wayland-desktops` skill). `wayvnc` supports `-k <kb_layout>` if non-US layouts are needed. |

---

## 3. Proposed Design

### Phase 1: Client & Transport Fixes (`d_vnc`, `noVNC`, `gnomewl`)

1. **`d_vnc` TigerVNC Viewer Options (`env.rc`):**
   - Pass `-AlertOnFatalError=0` / `-FullScreenSystemKeys=1` / `-PassSystemKeys=1` explicitly (and allow `d_vnc_opts=()` in `.env`, e.g. `-MenuKey=F8` or `-MenuKey=F9` for nested viewers so `F8` in the outer viewer opens the outer menu while `F9` opens the inner viewer's menu!).
   - In nested containers (`[ -n "${container:-}" ]`), automatically default `MenuKey` of nested `d_vnc` to `F9` so outer (`F8`) and nested (`F9`) VNC menus never collide.

2. **noVNC Ergonomics & Keyboard Lock Guidance (`start.sh` / noVNC defaults):**
   - Document and preconfigure noVNC URL defaults in `d_novnc` (e.g. `?resize=remote` or `?autoconnect=true&resize=scale` optional via `d_novnc_params`).
   - Verify `navigator.keyboard.lock()` in Chrome/Edge over `http://127.0.0.1:<port>/vnc.html` and `https://<host>:<port>/vnc.html`: clicking noVNC's **Fullscreen** button engages browser Keyboard Lock so `Alt+Tab`, `Super+Space`, and `Ctrl+W` go straight to the container desktop (`Esc` held for 2s exits fullscreen).
   - Test `Super+Space` and chorded modifiers end-to-end in a real Chrome browser via `devtools` (`chrome-devtools-mcp` / Playwright) against X11, `labwc`, and `gnomewl`.

3. **`gnomewl` Bridge Keyboard & Chord Reliability (`container/gnomewl/vnc-session`):**
   - Audit `xfreerdp3` flags on `:1`: ensure `/kbd:remap` / `+grab-keyboard` (or `/kbd:layout:0x00000409` configurable via `VNC_KBD_LAYOUT`) forwards `Super_L` (`0xFFEB`) + `space` without dropping the modifier release event.
   - Ensure `d_rdp` passes keyboard grab options cleanly to external `xfreerdp3`.

### Phase 2: Baseline Cross-Desktop Hotkey Table

Define a small **non-intrusive common hotkey baseline** across desktops (configured via `/etc/xdg/...` or `/usr/share/glib-2.0/schemas/99_vnc-desktop.gschema.override` so user overrides in `$HOME` always win):

| Action | Primary Chord | Fallback (Browser/noVNC safe, no `Super` or `Alt+Tab`) |
|---|---|---|
| **Open Terminal** | `Super+Return` (or `Ctrl+Alt+T`) | `Ctrl+Alt+T` (works inside browser tabs without OS eating `Super`) |
| **App Launcher / Run** | `Super+Space` (or `Alt+F2`) | `Ctrl+Alt+Space` or `Alt+F1` |
| **Switch Windows** | `Alt+Tab` | `Alt+Escape` or `Super+Tab` |
| **Close Window** | `Alt+F4` (or `Super+Q` on tiling) | Desktop titlebar / `Ctrl+Shift+Q` |
| **Maximize / Tile** | `Super+Up` / `Super+Left` / `Super+Right` | `Alt+F10` |
| **Lock Screen (`Super+L`, `Ctrl+Alt+L`)** | **Disabled / No-op** (Mandatory invariant) | Verified by `tests/lock.sh` |

Per-desktop implementation notes:
- **`openbox` (Arch) & `labwc` (Ubuntu/Arch):** Add `C-A-t` (terminal), `C-A-space` / `W-space` (menu/launcher), and `A-Tab` to `rc.xml` alongside `W-Return`.
- **`lxqt` (Ubuntu/Fedora/NGC):** Seed `/etc/xdg/lxqt/globalkeyshortcuts.conf` (or Openbox `rc.xml`) so `Ctrl+Alt+T` launches `qterminal` and `Super+Space` / `Alt+F2` opens `lxqt-runner`.
- **`gnome` (Flashback & Shell) / `gnomewl`:** Add `org.gnome.settings-daemon.plugins.media-keys` custom keybinding or verify built-in `Ctrl+Alt+T` → `gnome-terminal` in `99_vnc-desktop.gschema.override`.
- **`xfce`, `mate`, `cinnamon`, `kde`:** Verify `Ctrl+Alt+T` opens the installed terminal (many distros map `Ctrl+Alt+T` to `exo-open --launch TerminalEmulator` or `x-terminal-emulator`; verify the alternative is registered so it doesn't fail silently under `--no-install-recommends`!).
- **`hyprland`:** Add `CTRL + ALT + T` → `foot` alongside `SUPER + RETURN` in `container/hyprland/hyprland.lua` so browser-tab noVNC users without `Super` capture can still open a terminal immediately.

### Phase 3: Nested Desktop Modifier Escape Strategy

When running a nested desktop inside an outer VNC desktop:
- Nested `d_vnc` uses `-MenuKey=F9` (outer uses `F8`).
- Document & optionally support `VNC_MOD_PREFIX` (or recommend `Ctrl+Alt+*` in outer vs `Super+*` in fullscreen viewer, or toggling TigerVNC's `F8`/`F9` *Pass special keys* on the inner window only when focused).

---

## 4. Verification & Testing Plan

1. **Automated Hotkey Test (`tests/hotkeys.sh`):**
   - Similar to `tests/lock.sh`, run inside `d_test` (or standalone) via `d_exec -s`:
     - Inject `Ctrl+Alt+T` via `xdotool key ctrl+alt+t` (X11 / `gnomewl` `VNC_DISPLAY`) or RFB client (`wayvnc`), and assert a new terminal window PID/XID appears within 5 seconds!
     - Re-verify `Super+L` and `Ctrl+Alt+L` do **not** lock or block input (`tests/lock.sh`).
2. **Real Browser Chord Test (Playwright / `devtools`):**
   - Connect headless/headed Chrome to noVNC `vnc.html`, focus `#noVNC_canvas`, send `Control+Alt+KeyT` and `Meta+Space`, and capture a screenshot confirming launcher/terminal response across `gnome`, `lxqt`, `labwc`, and `gnomewl`.

## 5. Open Decisions
1. Should `Ctrl+Alt+T` (terminal) and `Ctrl+Alt+Space` (launcher/menu) be standardized across **all** 11 desktops as the universal "noVNC browser-tab-safe" chords?
2. On `gnome` / `lxqt` Agent Desktops (`gnome-antigravity`, `gnome-claude`, `lxqt-opencode`, `lxqt-codex`, `gnome-grok`), should we also bind a dedicated hotkey (e.g. `Ctrl+Alt+A` or `Super+A`) to launch/focus the primary AI Agent GUI app?

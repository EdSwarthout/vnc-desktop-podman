# Keyboard & Desktop Hotkeys Plan

> **Design Status:** Locked (`/grill-me` review complete)
> - **Scope:** **Transport and client fixes only** (`d_vnc`, `noVNC`, and the `gnomewl` RDP bridge).
> - **Non-Goal:** **Do not alter any desktop environment's stock shortcuts.** Every X11 and Wayland desktop keeps its upstream default bindings untouched (other than the existing `tests/lock.sh` screen-lock prevention invariant).

---

## 1. Problem Statement & Goals

Working inside a desktop over VNC, noVNC (browser), or RDP—and especially inside a **nested** VNC desktop inside an outer VNC desktop—hits transport-level keyboard interception:

1. **VNC Viewer & Host WM Interception (`d_vnc`):** The host OS window manager or outer VNC viewer eats system chords (`Alt+Tab`, `Super`, `Super+Space`, `Alt+F4`), and pressing `F8` inside a nested VNC desktop opens the **outer** viewer's popup menu instead of the inner viewer's menu.
2. **Browser Tab Shortcut Interception (`d_novnc`):** Normal browser tabs intercept `Ctrl+W`, `Ctrl+T`, `Ctrl+N`, and OS-level `Alt+Tab` / `Super+Space` unless noVNC engages the W3C Keyboard Lock API in fullscreen over a secure context.
3. **`gnomewl` RDP-in-VNC Bridge Chords:** As tracked in [../../TODO.md](../../TODO.md), `Super+Space` and multi-key chords passing through `noVNC` → `Xvnc :1` → `xfreerdp3` → `gnome-remote-desktop` → `gnome-shell` can lose modifier state or keyboard layout unless `xfreerdp3` grabs the keyboard and forwards layout metadata cleanly.

### Goals
- Ensure system chords (`Alt+Tab`, `Super`, `Super+Space`, `Super+Return`, workspace switches) reach each desktop's stock bindings reliably in `d_vnc`, `d_novnc`, and `d_rdp` / `gnomewl`.
- Prevent outer-vs-nested VNC menu key collisions (`F8` vs `F9`).
- Keep every desktop's stock shortcuts untouched and keep screen-lock hotkeys (`Super+L`, `Ctrl+Alt+L`) strictly inert (`tests/lock.sh`).

---

## 2. Locked Design & Implementation Steps

### 2.1 `d_vnc` TigerVNC Viewer Improvements (`env.rc`)
1. **Explicit System-Key Forwarding & User Options:**
   - Support an optional `d_vnc_opts=()` array in `.env` (or per command) so users can customize viewer behavior without editing `env.rc`.
   - TigerVNC 1.15 enables `FullscreenSystemKeys=1` by default (requesting Xwayland `wp_keyboard_shortcuts_inhibit` / X11 system-key grab when fullscreen; there is no `-PassSystemKeys` CLI flag).
2. **Automatic Outer vs. Nested `MenuKey` Split (`F8` vs `F9`):**
   - Top-level `d_vnc` (`$container` unset): keeps TigerVNC's standard `MenuKey=F8`.
   - Nested `d_vnc` (`$container` set): passes `-MenuKey=F9` (unless overridden in `d_vnc_opts`), so pressing `F8` controls the outer container's VNC viewer and pressing `F9` controls the nested container's VNC viewer (including toggling *Pass special keys directly to server* or fullscreen on just the inner desktop!).

### 2.2 `d_novnc` Browser Chord Capture (`env.rc` & `docs/README.md`)
1. **Configurable URL Parameters (`d_novnc_params`):**
   - Allow optional `d_novnc_params` in `.env` (e.g. `resize=remote` or `autoconnect=true`), never putting `password=` in the query string.
2. **Fullscreen Keyboard Lock Hook (`container/novnc-kbd-lock.js`):**
   - Upstream noVNC 1.6.0 calls `requestFullscreen()` without `navigator.keyboard.lock()`. Each distro's `vnc` stage installs `container/novnc-kbd-lock.js` at `/usr/share/novnc/app/kbd-lock.js` and loads it from `/usr/share/novnc/vnc.html`, calling `navigator.keyboard.lock()` on `fullscreenchange` (and `unlock()` on exit).
   - Chromium/Chrome supports `navigator.keyboard.lock()` **only** in a secure context (`http://127.0.0.1:<port>/vnc.html` locally, or `https://<host>:<port>/vnc.html` across the LAN—both already served by `start.sh`'s dual HTTP/HTTPS `websockify`!). Firefox doesn't support Keyboard Lock.
   - Document clearly in `docs/README.md`:
     - Clicking noVNC's **Fullscreen** button in a Chromium-based browser activates Keyboard Lock so `Alt+Tab`, `Super+Space`, and `Ctrl+W` pass straight to the container desktop (hold `Esc` to exit fullscreen).
     - In Firefox or windowed browser tabs, use noVNC's left sidebar **Extra Keys** (`Super/Win`, `Alt`, `Tab`) when the host OS intercepts `Super` or `Alt+Tab`.

### 2.3 `gnomewl` RDP Bridge & `d_rdp` Chord / Layout Fixes (`container/gnomewl/`)
1. **In-Container Bridge (`container/gnomewl/vnc-session`):**
   - Audit and update the fullscreen `xfreerdp3` invocation on `:1`:
     - Pass `+grab-keyboard`, `-toggle-fullscreen` (prevents `Ctrl+Alt+Enter` from dropping the bare-Xvnc bridge out of fullscreen), and `-decorations` (plus optional `/kbd:layout:$VNC_KBD_LAYOUT`) on `:1` so `Super_L` press/release and `Super+Space` chords are forwarded atomically over RDP to `gnome-remote-desktop`.
     - Verify modifier state never gets "stuck" (`Super` held down) across focus changes in noVNC and `vncviewer`.
2. **External RDP Client (`d_rdp` in `env.rc`):**
   - Support `d_rdp_opts=()` in `.env` (for `/kbd:layout:...` or multi-monitor flags) and ensure `+grab-keyboard` works cleanly when the `xfreerdp3` window is focused.

---

## 3. Verification & Testing Plan

1. **Automated Transport Chord Test (`tests/hotkeys.sh`):**
   - Without adding custom DE shortcuts, test that key chords injected at the **display transport boundary** reach the active desktop session:
     - **X11 desktops:** Verify `xdotool` chord delivery on `:1` and re-verify `tests/lock.sh` (`Super+L`, `Ctrl+Alt+L` never lock).
     - **`gnomewl` bridge:** Send `Super_L` / `Super+s` / `Super+Space` on `VNC_DISPLAY` (`:1`, outside RDP) → verify `gnome-shell` on `wayland-0` receives the chord through `xfreerdp3` → `gnome-remote-desktop`!
     - **`labwc` / `hyprland` (`wayvnc`):** Drive a throwaway `vncviewer` on a private `Xtigervnc :55` (as documented in `wayland-desktops` skill) sending stock `Super+Return` and confirm `foot` opens on `wayland-0` / `wayland-1`.
2. **Real Browser `noVNC` Test (`devtools` / Playwright):**
   - Open `http://127.0.0.1:<novnc_port>/vnc.html` in Chrome via `d_chrome` / Playwright against `gnome`, `lxqt`, `labwc`, and `gnomewl`, authenticate, send chorded modifier keystrokes (`Alt+F2`, `Super+Space`, noVNC Extra Keys toggle), and inspect screenshots to confirm clean modifier press + release.
3. **Unit Tests (`tests/test_env.sh` & `tests/shellcheck.sh`):**
   - Assert `d_vnc` passes `-MenuKey=F9` when `$container` is set, omits `-MenuKey=F9` on the host, and honors `d_vnc_opts=()`.

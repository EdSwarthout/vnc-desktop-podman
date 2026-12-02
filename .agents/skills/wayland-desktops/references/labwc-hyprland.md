# labwc + wayvnc & Hyprland (wlroots)

## labwc + wayvnc
Files: `container/labwc/{Containerfile,rc.xml,menu.xml,autostart,labwc-no-file-caps.hook}`, `container/vnc-wayland`.

- `vnc-wayland` (bash): makes `/tmp/runtime-<uid>`, removes stale `wayland-*` sockets
  (`podman restart`), writes wayvnc's config into the runtime dir (tmpfs), keeps the RSA
  key in `~/.config/wayvnc/rsa_key.pem` (`openssl genrsa -traditional`; stable "server key
  fingerprint"), `eval "$(dbus-launch --sh-syntax)"`, runs `/usr/local/bin/vnc-session`
  (execs labwc), waits for `wayland-0`, `wlr-randr --output HEADLESS-1 --custom-mode`,
  then for `VNC_WAYLAND_SERVE`'s socket/output if set (hyprland), then
  `wayvnc -r [-o OUT] -C conf 0.0.0.0 5901` in a **restart loop** (a subshell: restarts
  wayvnc while the session lives, 5 quick failures in a row give up). Exits when the
  session ends (or the loop gives up): the same contract as `vncserver-wrapper`, so
  `start.sh`'s `wait -n` and websockify are unchanged. `_d_session_sh` skips `wayvnc`
  and the loop (comm `vnc-wayland`).
- **Renderer**: gles2 fails without `/dev/dri` ("no DRM FD available"); pixman is fine.
  `vnc-wayland` sets `WLR_RENDER_DRM_DEVICE` to the first `/dev/dri/renderD*` it can
  open whose vendor isn't NVIDIA and picks gles2 on it, else pixman; it logs
  `vnc-wayland: renderer …` (podman logs). `WLR_RENDERER`/`WLR_RENDER_DRM_DEVICE` in the
  environment override that.
- **Auth**: wayvnc 0.9.1 has **no VncAuth**. Config `enable_auth=true`, `username`,
  `password`, `rsa_private_key_file`, `relax_encryption=true` → RA2_256/RA2 (TigerVNC
  1.13+, from `VNC_USERNAME`/`VNC_PASSWORD` in the viewer's environment) and Apple DH
  (noVNC 1.6 asks for both). Older viewers can't connect. **noVNC needs a secure
  context** for it: its ARD/RSA-AES code uses `window.crypto.subtle`, which browsers
  give only to HTTPS or `localhost` pages, so `http://<host>:<port>` from another machine
  fails with "Cannot read properties of undefined (reading 'importKey')". Use
  `https://<host>:<port>/vnc.html` (websockify serves both; see `start.sh`). VncAuth on
  the X desktops is plain-JS DES, so they work over HTTP. `d_vnc` decides by
  `d_wayland_desktops` in `env.rc`.
- **Password source**: `~/.config/tigervnc/passwd.plain` (mode 600, full password,
  written by `start.sh` on first boot only for vnc-wayland images), else the TigerVNC
  `passwd` decoded (`openssl enc -d -des-ecb -K e84ad660c4721ae0 -nopad -provider legacy
  -provider default`, first 8 characters only: nested instances, which get a copy of the
  parent's `passwd`). The Containerfile asserts that decode works.
- **Exit**: menu Exit, or `LABWC_PID=$(pgrep -o -x labwc) labwc --exit` (`--exit` needs
  `LABWC_PID`, set only in labwc's children).
- Config in `/etc/xdg/labwc/{rc.xml,menu.xml,autostart}` (a `~/.config/labwc/` file of
  the same name overrides). No panel; Super+Return = foot.
- Why labwc, not sway: Arch's sway has `cap_sys_nice=ep` (breaks under nested podman);
  labwc was proven headless before.
- **Arch stage** (`archlinux` in `container/labwc/Containerfile`): the same files; the
  menu `sed`s Chrome to `chromium`. Arch's labwc 0.20.3 *also* ships `cap_sys_nice=ep`
  now: exec fails in a nested container (the cap isn't in its bounding set).
  `container/labwc/labwc-no-file-caps.hook` in `/etc/pacman.d/hooks/` runs
  `setcap -r /usr/bin/labwc` after every install/upgrade (so `vnc-pkg upgrade` can't bring
  it back); the build asserts `getcap` is empty. `d_test` passed on CPU and with
  `d_dri_render=auto` (nested, Intel). Arch's bash prompt sets the terminal title from
  `$USER@$HOSTNAME`: nested it shows the parent's host name and no user (cosmetic).
- **Arch: neatvnc rebuilt for Apple DH.** Arch's neatvnc 1.0.3 (built with nettle 4.0)
  **aborted** the moment a client chose Apple DH (type 30), which noVNC (1.7, no RA2
  5/129) always does: `initialise_p()` in `src/crypto/nettle/key.c` passes length 0 to
  `base16_decode_update()`, which nettle 4 takes as the buffer size, so
  `assert(len == sizeof(buf))` fails. Upstream fix `8057ec4` is on master only (not in
  v1.0.4). Both Arch Wayland Containerfiles have a `neatvnc-archlinux` builder stage
  running `container/archlinux/neatvnc-rebuild build /out` (Arch's version, its
  PKGBUILD's options, plus whichever of `5b190f0 f97805d 8057ec4` its tag lacks), and
  the `archlinux` stage `install`s the library over the package's file (same package
  version required; nothing to do once Arch's tag has them). Verified: `d_test` (offers
  `[129, 5, 30]`, survives choosing 30) and a real Apple DH login (SecurityResult 0).
  The earlier workaround, `WAYVNC_RELAX_ENCRYPTION=false` (RSA-AES only), is still in
  `vnc-wayland`. A `vnc-pkg upgrade` bringing a new neatvnc reverts to Arch's library.

## hyprland: Hyprland nested in labwc (Arch, GPU only)
Files: `container/hyprland/{Containerfile,vnc-session,hyprland.lua,labwc-rc.xml}`, plus
`container/labwc/labwc-no-file-caps.hook`.

- **Why nested**: Hyprland 0.57.2 / aquamarine 0.16.0 can't render headless (headless
  backend has no allocator) or on a bare render node (DRM backend takes `card*` only).
  As a client of labwc (wlroots headless, gles2 on the node), aquamarine's Wayland
  backend allocates GBM buffers on the node from labwc's dmabuf feedback. **CPU only
  fails** (pixman labwc, no dmabuf node): `CBackend::create() failed!` abort. So
  `d_gpu_desktops=(hyprland)`: `d_run` refuses it without a node; `vnc-session` exits
  with a hint if `vnc-wayland` didn't pick gles2.
- `vnc-session`: `env -u WAYLAND_DISPLAY labwc -C /etc/vnc-hyprland/labwc &` (takes
  `wayland-0`; the parent config: no decorations, maximize all, no bindings), wait for
  the socket, `WAYLAND_DISPLAY=wayland-0 Hyprland --config … &` (makes `wayland-1`),
  `wait -n` on both, kill both on exit/TERM. No exec trick needed: `vnc-wayland` exports
  `WAYLAND_DISPLAY=wayland-1` (from `VNC_WAYLAND_SERVE=wayland-1:WAYLAND-1`) to the
  session, so `d_exec -s`, `lock.sh` (`-s`) target Hyprland; `screenshot.sh` without
  `-s` shoots labwc's output, which is Hyprland's window (same picture).
  `HYPRLAND_INSTANCE_SIGNATURE` isn't in the session env: use `hyprctl -i 0`.
- **aquamarine 0.16** needs none of Omarchy's 0.15.1 workarounds (no `wtype` nudge, no
  disabled-monitor start + `hyprctl reload`): `WAYLAND-1` appears at once at labwc's
  `$VNC_RESOLUTION`. wayvnc on `WAYLAND-1` with `-r` works; Hyprland shows i915
  `drm-engine-render` time.
- **Config is Lua only** in 0.57 (a hyprlang `.conf` → "lua config error … emergency
  binds"). API: `hl.config({...})`, `hl.monitor`, `hl.bind("SUPER + X", hl.dsp.…)`,
  `hl.dsp.exec_cmd`, `hl.dsp.exit()`, `hl.on("hyprland.start", fn)`; stubs in
  `/usr/share/hypr/stubs/hl.meta.lua`, example `/usr/share/hypr/hyprland.lua`.
  Colours as strings (`"rgb(2e3440)"`): a bare `0x2e3440` has alpha 0 (black).
  `misc.disable_watchdog_warning` hides "started without start-hyprland";
  `ecosystem.no_update_news`/`no_donation_nag` stop first-run dialogs. Runtime changes:
  `hyprctl -i 0 eval 'hl.config(…)'`, `hyprctl -i 0 dispatch 'hl.dsp.…()'`.
- **Pointer: software cursors** (`cursor.no_hardware_cursors = 1`). Hyprland's default
  (2, auto; 0 too) nested in labwc uses a "hardware" cursor (the parent draws it): a
  pointer move doesn't redraw Hyprland's output, so wayvnc (`-r` draws the pointer into
  frames) sends **no update**: the pointer was invisible over foot and jumped over emacs
  (whenever the window repainted), top-level on hwd23 and nested alike. Measured with an
  RFB client: 0 of 10 moves brought an update with 2 or 0, 10 of 10 with 1.
  `tests/wayvnc_pointer.sh` (in `d_test` for wayvnc desktops) checks this: a second
  wayvnc without login on 127.0.0.1:5999 inside the instance (`-S` its own control
  socket: "Another wayvnc process is already running" otherwise) + `rfb_pointer.py`.
  Pointer input itself was fine (`hyprctl -i 0 cursorpos` follows).
- **wtype doesn't trigger Hyprland binds** (Super+Return via `wtype -M logo` did
  nothing; typing text works; `hyprctl dispatch` of the same bind works), but **a real
  VNC client does**: TigerVNC (RA2_256) on a private `Xtigervnc :55`, keys by `xdotool`
  on `:55`: Super+Return opened a terminal, Super+Shift+E exited (container stopped).
  Script binds with `hyprctl -i 0 dispatch`, not wtype. Never drive xdotool on the
  parent's own `:1` (the user's desktop); give the viewer a throwaway `HOME` (its
  "Server key fingerprint" prompt writes known hosts).
- wayvnc's restart loop checked: `kill -ABRT` wayvnc → new PID within seconds, the
  container and Hyprland's windows stay.

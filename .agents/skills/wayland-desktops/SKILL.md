---
name: wayland-desktops
description: >-
  Runbook and notes for the Wayland desktops in vnc-desktop-podman: labwc
  (wlroots headless + wayvnc, container/vnc-wayland; Ubuntu, Arch), hyprland (Arch:
  Hyprland nested in a headless labwc on a GPU render node) and gnomewl (GNOME Shell 50
  headless + gnome-remote-desktop shown on Xvnc by xfreerdp3, the RDP-in-VNC bridge).
  Use when changing, debugging or testing labwc/hyprland/gnomewl, vnc-wayland, d_rdp, RDP or
  wayvnc auth, Xwayland, lock.sh Wayland/bridge modes, or when adding another Wayland
  compositor, distro stage or GPU support.
---

# Wayland desktops

Wayland compositors can't be a session on the TigerVNC X server, so the three Wayland
desktops use two patterns (wlroots + wayvnc, or headless GNOME Shell + RDP-in-VNC bridge).

| | `labwc` | `hyprland` | `gnomewl` |
|---|---|---|---|
| Files | `container/labwc/Containerfile`, `container/vnc-wayland` | `container/hyprland/{Containerfile,vnc-session,hyprland.lua,labwc-rc.xml}`, `container/vnc-wayland` | `container/gnomewl/{Containerfile,vnc-session,mock-logind.py,mock-session-manager.py,grd-set-credentials}` |
| Compositor | labwc, `WLR_BACKENDS=headless`, `WLR_RENDERER=pixman` (or `gles2` with GPU) | Hyprland nested in headless labwc (**GPU render node only**, `d_dri_render`) | `gnome-shell --headless --wayland --virtual-monitor $VNC_RESOLUTION` |
| VNC server | **wayvnc** on 5901 (no Xvnc) | **wayvnc** on 5901 (`VNC_WAYLAND_SERVE=wayland-1:WAYLAND-1`) | Xvnc `:1` as everywhere; a full-screen `xfreerdp3` on it shows the Shell via RDP |
| Started by | `start.sh` runs `vnc-wayland` instead of `vncserver` when `/usr/local/bin/vnc-wayland` exists | same (`vnc-wayland`) | `xstartup` → `dbus-launch` → `vnc-session`, like the X desktops |
| Login | user name + password (RA2 / Apple DH) | user name + password (RA2 / Apple DH) | VNC password as usual; RDP: user + `~/.config/vnc-desktop/rdp-pass` |
| Screenshot | `grim` | `grim` | `scrot` on `:1` |
| `lock.sh` mode | Wayland (`foot` + `wtype`) | Wayland (`foot` + `wtype`) | bridge (xterm on Xwayland, keys via xdotool on `VNC_DISPLAY`) |
| Idle cost | small | small (GPU) | ~1.3 GB RSS, ~370 threads |

Both on Ubuntu 26.04, `labwc` also on Arch (amd64); `d_test` passes on amd64 (nested) and
arm64 (DGX Spark, top-level; Ubuntu); `hyprland` (Arch) passes top-level on hwd23 with
`d_dri_render=auto` (Intel UHD 770) and nested. CPU rendering by default, a GPU render node with `d_dri_render` (below);
runtime dir `/tmp/runtime-<uid>`, socket `wayland-0`, Xwayland
on `:0`.
Target names never have a hyphen: `env.rc` reads `X-Y` as desktop `X` + agent `Y`.

## labwc + wayvnc
- `vnc-wayland` (bash): makes the runtime dir, removes stale `wayland-*` sockets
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
  now (Omarchy's older snapshot didn't): exec fails in a nested container (the cap isn't
  in its bounding set). `container/labwc/labwc-no-file-caps.hook` in
  `/etc/pacman.d/hooks/` runs `setcap -r /usr/bin/labwc` after every install/upgrade
  (so `vnc-pkg upgrade` can't bring it back); the build asserts `getcap` is empty.
  `d_test` passed on CPU and with `d_dri_render=auto` (nested, Intel). Arch's bash prompt
  sets the terminal title from `$USER@$HOSTNAME`: nested it shows the parent's host
  name and no user (cosmetic).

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
`container/labwc/labwc-no-file-caps.hook`. The pattern is Omarchy's render-node mode
(research), with Arch's current packages.
- Why nested: Hyprland 0.57.2 / aquamarine 0.16.0 can't render headless (headless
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
  `HYPRLAND_INSTANCE_SIGNATURE` isn't in the session env: `hyprctl -i 0`.
- **aquamarine 0.16 needs none of Omarchy's 0.15.1 workarounds** (no `wtype` nudge, no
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

## gnomewl: GNOME Shell over the RDP-in-VNC bridge
`vnc-session` startup, in order (logs in `~/.cache/vnc-desktop/gnomewl/`):
1. Private "system" bus at `$XDG_RUNTIME_DIR/system_bus_socket`; the config is generated
   because `dbus-daemon` wants a `<listen>` even with `--address`. `mock-logind.py` on it
   (without it: "Failed to start state machine", but things work; keep it).
   `mock-session-manager.py` on the session bus: `org.gnome.SessionManager` stand-in;
   Log Out / Power Off open the Shell's dialog, confirming sends SIGTERM to gnome-shell.
2. Passwordless plaintext default keyring (same writer as `container/claude/`): grd
   keeps its RDP credentials there.
3. `env -u DISPLAY gnome-shell --headless …` (keep it off Xvnc's `:1`); wait for
   `wayland-0`, then for Xwayland's display and mutter's cookie
   `$XDG_RUNTIME_DIR/.mutter-Xwaylandauth.*` (X clients fail without `XAUTHORITY`:
   "Missing X server"). `dbus-update-activation-environment` with them, or D-Bus-
   activated apps (gnome-terminal-server, nautilus) open on `:1` (from `dbus-launch`).
4. The 11 useful `gsd-*` plugins started directly: **GNOME 50's gnome-session needs
   systemd** (only starts `gnome-session@gnome.target`), no fallback.
5. pipewire, wireplumber, TLS cert into `~/.config/vnc-desktop/rdp-tls.{crt,key}`,
   random `rdp-pass` if `start.sh` didn't write one (nested),
   `grd-set-credentials` (stdin), grd in a restart loop while the Shell lives.
6. `exec "$0" bridge <shell pid>`: the bridge loop runs `xfreerdp3 /args-from:stdin`
   (one argument per line incl. `/p:` and empty `/d:`; `/from-stdin` prompts for the
   domain) with `-clipboard /f /cert:ignore`, in the background with `wait -n` on it and
   a Shell watcher, so SIGTERM is handled at once. When the Shell ends: kill all
   descendants, exit → `vncserver` exits → the container stops.

Key facts and traps:
- **Why the exec**: `d_exec -s` copies `/proc/<session pid>/environ`, which is the
  *starting* environment; `export` in bash doesn't change it. After the exec it holds
  `WAYLAND_DISPLAY`, `DISPLAY=:0`, `XAUTHORITY`, `VNC_DISPLAY=:1` (d_exec copies
  `VNC_DISPLAY` too). The session process is the child of the vncserver wrapper that isn't
  Xvnc (`_d_session_sh`).
- **`USER` isn't set by podman**: export `USER=${USER:-$(id -un)}`, else grd stores an
  empty user name and xfreerdp3 gives up (`ERRCONNECT_CONNECT_CANCELLED`).
- **`grdctl rdp set-credentials`** takes the password only as an argument or from a tty
  prompt, and **segfaults reading a pipe**. `grd-set-credentials` (python3-gi +
  `gir1.2-secret-1`) stores the same keyring item: schema
  `org.gnome.RemoteDesktop.RdpCredentials`, no other attributes, secret = printed
  `a{sv}` GVariant `{'username': <'u'>, 'password': <'p'>}`. Verify with
  `grdctl status --show-credentials` (mask the password when printing).
- `grdctl rdp enable` needs systemd: RDP `enable`/`view-only` are set in the gschema
  override. `set-tls-cert` prints "BIO_new failed for certificate"; TLS still works.
- **Clipboard**: a client with the clipboard on makes grd `g_error` in its FUSE
  clipboard (`fusermount3: mount failed: Permission denied`; container root lacks
  `CAP_SYS_ADMIN`). grd has no setting to turn it off; the restart loop recovers in ~2 s,
  dropping every client. External clients need `-clipboard`. A `freerdp-proxy3` filter
  (`[Channels] Clipboard=false`) dropped the channel but its NLA to grd stalled: open.
- **No lock**: without GDM there is no ScreenShield: `org.gnome.ScreenSaver.Lock` errors
  "ScreenShield was not provided", Super+L does nothing. Lockdown/screensaver/idle keys are
  off in the override anyway.
- `gnome-screenshot` hangs on the Shell's screenshot interface: the image has `scrot`
  only (the build asserts `! command -v gnome-screenshot`).
- Ports: `d_rdp_ports0=([gnomewl]=7450)`; `d_run` adds `-p ${bind}7450+N:3389` only with
  `d_rdp=1`; `d_rdp` runs `xfreerdp3 /args-from:stdin /cert:tofu -clipboard` with the
  home's `rdp-pass`. The bridge and external clients see the same screen (mirror mode).
- Chrome works with `--ozone-platform=wayland` and `=x11`; Electron apps (OpenCode
  Desktop) pick Wayland themselves. Agent desktops on gnomewl (`gnomewl-opencode`) need
  no env.rc change but aren't built or tested yet; `claude` stays on `gnome`.

## GPU render node (`d_dri_render`)
Opt-in in `env.rc`, default CPU. `_d_dri_node` resolves it: `auto` → first
`/dev/dri/renderD*` whose `/sys/class/drm/<node>/device/vendor` is `0x8086` (Intel) or
`0x1002` (AMD), never `0x10de` (NVIDIA: no Mesa driver in the image); an explicit
`/dev/dri/renderDNNN` must exist (NVIDIA only warns); anything else fails `d_run`.
`_d_run_args` adds `--device <node> --group-add keep-groups` (access through the host
user's `render` group: the node shows as `nobody:nogroup` inside, groups as 65534;
needs crun). Never `card*` (drives the host's monitors) or all of `/dev/dri`.
- labwc: `vnc-wayland` finds the node (above); mutter (gnomewl) opens it itself
  ("Created gbm renderer", Mesa iris). The images already have Mesa
  (`libgl1-mesa-dri`, `mesa-libgallium`, `libgbm1`, `libegl-mesa0`).
- Nested works: the parent's `/dev/dri/renderD128` passes on with the same options, and
  `/sys/class/drm` (all host nodes) is visible for `auto`.
- Check: compositor fds (`ls -l /proc/<labwc|gnome-shell pid>/fd | grep renderD`; `d_test`
  does it when `d_dri_render` is set), and GPU time in
  `/proc/<pid>/fdinfo/<fd>` (`drm-driver: i915`, `drm-engine-render` growing).
- Hosts: hwd23 (amd64) `renderD128` = Intel UHD 770 (iris), `renderD129` = NVIDIA RTX
  4090, `card1` = host monitors: `auto` picks `renderD128`. DGX Spark (arm64)
  `renderD128` = NVIDIA GB10: `auto` passes nothing.

## Secrets
Never put a password on a command line or in an environment: `/proc/*/cmdline` and
`environ` are checked. Pass it on stdin (`grd-set-credentials`, `xfreerdp3
/args-from:stdin`) or in a mode-600 file in the runtime dir (wayvnc). The plaintext
copies (`passwd.plain`, `rdp-pass`, the plaintext keyring, all mode 600) are as strong as
TigerVNC's `passwd`. Don't print them while debugging: mask with
`sed -E 's/[0-9a-f]{32}/<PW>/'` or similar.

## Testing (see also the nested-testing skill)
```bash
source ./env.rc
d_test 1 gnomewl labwc            # 18 checks each; add lxqt as an X regression
d_target=gnomewl d_select 1; d_run; sleep 40
cat "$d_home/.cache/vnc-desktop/gnomewl/session.log"     # setup errors, bridge restarts
d_exec -s sh -c 'env | grep -E "^(DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|VNC_DISPLAY)="'
cp -r tests "$d_home/.t"; d_exec -s bash "/home/$d_user/.t/lock.sh"   # bridge mode
d_rdp=1 d_target=gnomewl d_run    # then an external client on 7450+N, clipboard off
d_exec -s gdbus call --session --dest org.gnome.SessionManager \
    --object-path /org/gnome/SessionManager --method org.gnome.SessionManager.Logout 1
                                  # container must exit ("vncserver exited")
```
- `d_test`'s "VNC server survives a client" check: an RFB handshake on 5901 (python3 in
  the instance) that chooses Apple DH (30) when offered, then compares the server's PID
  before/after (catches a crash that the wayvnc restart loop would otherwise hide).
- hyprland: `d_distro=archlinux d_dri_render=auto d_test N hyprland`.
- No password leak: grep every `/proc/[0-9]*/{cmdline,environ}` in the instance for the
  contents of `rdp-pass` / `passwd.plain`.
- Without an RDP client on the parent, test the published port with
  `podman run --rm -i --network host --entrypoint xfreerdp3 localhost/vnc-desktop-ubuntu:gnomewl-2604 /args-from:stdin`
  and `/auth-only` (right password rc 0, wrong one fails).
- `pkill -f PATTERN` inside `podman exec sh -c '…PATTERN…'` kills that shell too: use a
  bracket (`'[g]nome-shell'`) or a separate exec.
- Resources: `ps -eo nlwp=` / `rss=` sums; nested instances share the parent's `pids.max`.

## Not done yet
- Does the FUSE clipboard work in a top-level instance (`d_test` passed top-level on
  arm64, but it doesn't use an RDP client with the clipboard on)? A top-level amd64 run.
- A real RDP client with `d_rdp=1`; Super+Space and other chords through noVNC in a real
  browser; Antigravity over Xwayland; keyboard layouts through RDP.
- labwc stages for Debian 13 (labwc 0.8.3) and Fedora 45 (labwc 0.20.2): wayvnc 0.9.1,
  wlr-randr, grim, wtype, foot, Xwayland are packaged on both. Check their labwc for file
  caps (`getcap`) as on Arch. Arch: no sway (file cap).
- GPU: NVIDIA CDI on the DGX Spark (`--device nvidia.com/gpu=all`) is untried; AMD
  render nodes are untested (top-level Intel: hyprland on hwd23 passed).
- Arch labwc/hyprland: drop `neatvnc-rebuild` once Arch's neatvnc has `8057ec4`; Omarchy as a target.
- Dropped: KMS on vkms (host modprobe, root fakes, 1024x768, CPU anyway).

# gnomewl: GNOME Shell over the RDP-in-VNC Bridge

Files: `container/gnomewl/{Containerfile,vnc-session,mock-logind.py,mock-session-manager.py,grd-set-credentials}`.

## `vnc-session` startup order (logs in `~/.cache/vnc-desktop/gnomewl/`)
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
   domain) with `-clipboard /f -decorations -toggle-fullscreen +grab-keyboard /cert:ignore`
   (plus optional `/kbd:layout:$VNC_KBD_LAYOUT`), in the background with `wait -n` on it and
   a Shell watcher, so SIGTERM is handled at once and `Ctrl+Alt+Enter` never drops the
   bare-Xvnc bridge out of fullscreen. When the Shell ends: kill all
   descendants, exit → `vncserver` exits → the container stops.

## Key facts and traps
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
- **Ports**: `d_rdp_ports0=([gnomewl]=7450)`; `d_run` adds `-p ${bind}7450+N:3389` only with
  `d_rdp=1`; `d_rdp` runs `xfreerdp3 /args-from:stdin /cert:tofu -clipboard` with the
  home's `rdp-pass`. The bridge and external clients see the same screen (mirror mode).
- Chrome works with `--ozone-platform=wayland` and `=x11`; Electron apps (OpenCode
  Desktop) pick Wayland themselves. Agent desktops on gnomewl (`gnomewl-opencode`) need
  no env.rc change but aren't built or tested yet; `claude` stays on `gnome`.

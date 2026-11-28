# Wayland desktops: review of research-20261117 and plan (Claude Code)

Status: Phases 1 and 2 done (2026-11-26), Phases 3 (`gnomewl`, amd64 nested) and 4 (docs)
done (2026-11-28), branch research/wayland-cc; next: arm64 and host runs (§5). Phase 1's results are in [phase1/README.md](phase1/README.md), and its design
changes are folded into §2 below (reviewed 2026-11-28). Planned 2026-11-26. Builds
on research/wayland (with deb/, vnc-pkg, AGENTS.md); input: origin/research-20261117 (3307cbf) and ./PLAN.md. Revision 2 of
./PLAN-cc.md, with PLAN.md's strong points folded in (comparison: ./PLAN-compare.md).
Supersedes ./PLAN.md where they differ.

## 1. Review of `research-20261117`

**Proven, and worth keeping**
- `gnome-shell --headless --wayland` (Shell 50.1) runs without systemd on amd64 (hwd23)
  and arm64 (DGX Spark), with no `/dev/dri`, no root and no host setup. It needs a private
  system bus (`system-bus.conf`) and `mock-logind.py` for a clean start ("Failed to start
  state machine" without it). Any number of instances can run at once.
- An Intel render node passed in is used with no script change (gbm renderer, iris). The
  NVIDIA node on the Spark is untried (it needs CDI).
- gnome-remote-desktop works both ways: mirroring the Shell's monitor (`rdp.sh`,
  credentials in the keyring) and headless (`rdp-headless.sh`, a monitor per client,
  `credentials.ini`). Chrome works with `--ozone-platform=wayland`, and mouse input works.
- The workarounds are written down: `grdctl … enable` needs systemd, so set the gsettings
  keys instead. Set credentials before the daemon starts (`SEC_E_MESSAGE_ALTERED`).
  The FUSE clipboard aborts the daemon, so connect with `-clipboard`.

**Drop**
- KMS on vkms (`kms.sh`, `fake-run.sh`): it works on both machines but brings nothing.
  It needs a host `modprobe`, root `/run` fakes, 1024x768, one instance per card, and
  still renders on the CPU. ./PLAN.md says the same.

**Problems in the prototypes, to fix when integrating**
- They hard-code `/home/ed/shell` and uid 1001, including the `<listen>` path in
  `system-bus.conf`. The password sits in a plaintext `rdp-pass`, and packages were
  installed by hand as root, not in a Containerfile. Image names are the old `u2604cc:*`.
- Only bare `gnome-shell` ran: no gnome-settings-daemon, no Xwayland. Lock and Log Out are
  untested. There's no screenshot route (`gnome-screenshot` hangs, Shell.Screenshot is
  "not allowed"), and no browser access.
- Omarchy: it works, but it's standalone (`o_*`), amd64 only, a 7.5 GB rootfs from the
  ISO, with two aquamarine 0.15.1 workarounds, and its lock screen accepts any character.
  Out of scope here: leave it on `research-20261117`.

**Gaps in ./PLAN.md that this plan closes**
- It names the target `gnome-wayland`. `env.rc` reads every `X-Y` target as desktop
  `X` + agent `Y` (`_d_distro`: `_d_layer=${d_target##*-}`), so it would look for
  `container/wayland/`. Target names here have no hyphen.
- It never decides how GNOME fits the noVNC workflow, or which grd mode to use (headless
  gives the bridge and an RDP client separate monitors).
- The test and session helpers only know X: `start.sh` always runs `vncserver`,
  `_d_session_sh` looks for vncserver's child, `_d_wait_ready` and `lock.sh` use
  `xdotool`, and `d_exec -s` passes no `WAYLAND_DISPLAY`/`DISPLAY`.
- GNOME 50's `gnome-session` probably needs systemd (Debian's 48 still had a fallback). To
  be checked, not assumed.
- wayvnc has no classic VncAuth: its auth is RSA-AES or TLS with a user name and password.
- Its labwc websockify points at `127.0.0.1:5900`, but `start.sh` uses 5901. Here it
  stays 5901.
- Its GNOME session ends when the RDP daemon exits, so a client with the clipboard on
  (grd's FUSE abort) would stop the container. Here grd is restarted, and the session
  ends only with gnome-shell.
- "Branched from `main` at `eed45b9`": `eed45b9` is this branch's own AGENTS.md commit.
  The base on main is `eb0f1f3`.

## 2. Design

Two Ubuntu 26.04 desktops on `browser`, amd64 + arm64, CPU rendering. GPU opt-in isn't
part of this plan. A Mesa render node added to `d_run_opts` by hand (`--device
/dev/dri/renderDNNN --group-add keep-groups`) is used by mutter with no change, but only
on the right host and node. Never hard-code `renderD128`, and never pass `card*` or all of
`/dev/dri`:

| Host | Arch | Render nodes | Use |
|---|---|---|---|
| hwd23 | amd64 | `renderD128` Intel UHD 770 (Mesa iris), `renderD129` NVIDIA RTX 4090 | CPU, or `renderD128` only. Never `card1` (drives the host's monitors) or `renderD129` |
| DGX Spark | arm64 | `renderD128` NVIDIA GB10 (no Mesa driver) | CPU only. NVIDIA CDI is a separate, untried investigation |
| Debian 13 / no vkms (hwd4) | amd64 | none needed | CPU (headless needs no `/dev/dri`) |

The desktops:

| | `gnomewl` (GNOME Shell 50, Wayland) | `labwc` (wlroots, Wayland) |
|---|---|---|
| Directory | `container/gnomewl/Containerfile`, stage `ubuntu` | `container/labwc/Containerfile`, stage `ubuntu` (Fedora/Arch later) |
| Compositor | `gnome-shell --headless --virtual-monitor $VNC_RESOLUTION`, private system bus + mock logind | `labwc` with `WLR_BACKENDS=headless`, `WLR_RENDERER=pixman` (or gles2 on llvmpipe, whichever works) |
| Remote | **Bridge**: Xvnc `:1` as today, and `vnc-session` runs a full-screen `xfreerdp3` to grd on 127.0.0.1:3389. Optional published RDP: `d_rdp=1` → `-p 7450+N:3389` | `wayvnc` on 5901 in place of Xvnc, same websockify/noVNC on 6080 |
| Ports | Ubuntu's 6900+N / 6080+N; RDP 7450+N only with `d_rdp=1` | Ubuntu's 6900+N / 6080+N |
| Screenshot | `scrot` on `:1` (the bridge shows the Shell) | `grim` |

**gnomewl session** (`/usr/local/bin/vnc-session`, started by xstartup under `dbus-launch`
as usual, so `start.sh` doesn't change for it):
1. Private system bus at `$XDG_RUNTIME_DIR/system_bus_socket`, config generated or with
   `--address` only, no hard-coded uid. `mock-logind.py` goes to
   `/usr/local/libexec/vnc-desktop/`.
   `dbus-daemon` wants a `<listen>` in its config even with `--address`, so the config is
   generated with the socket path. `mock-session-manager.py` goes there too: it stands in
   for `org.gnome.SessionManager`, so Log Out / Power Off open the Shell's dialog and a
   confirm sends SIGTERM to gnome-shell (without it Log Out does nothing).
2. Without `DISPLAY`: `gnome-shell --headless --wayland --virtual-monitor
   ${VNC_RESOLUTION:-1440x900}` (Xwayland on, i.e. no `--no-x11`), on the session bus
   from `dbus-launch`. gnome-session is out (GNOME 50 needs systemd for it): the session
   starts these 11 `gsd-*` plugins itself: a11y-settings color datetime housekeeping
   keyboard media-keys power screensaver-proxy sharing sound xsettings.
3. `pipewire`, `wireplumber`, `gnome-remote-desktop-daemon` in **mirror mode** (rdp.sh
   style): the bridge and any RDP client see the same screen, like VNC `-Shared`. It
   needs the passwordless default keyring: reuse the writer from `container/claude/`
   (`Default_keyring.keyring` + `default`, only when missing). TLS cert generated once
   into `~/.config/vnc-desktop/rdp-tls.{crt,key}`.
4. **RDP password**: `start.sh`'s first-boot passwd block also writes
   `~/.config/vnc-desktop/rdp-pass` (600) from `passwd.init`, so it's the VNC password,
   and only when the image has `gnome-remote-desktop`. If there's no `passwd.init`
   (nested: a copy of the parent's `passwd`), it writes a random one. `vnc-session`
   stores it with `grd-set-credentials` (stdin; `grdctl rdp set-credentials` only takes
   it as an argument or from a prompt, and segfaults without a terminal) before the
   daemon starts
   (`USER=${USER:-$(id -un)}`: podman doesn't set it, and an empty user name breaks the
   login), and `xfreerdp3` reads it with `/args-from:stdin` (one argument per line,
   `/p:…` and an empty `/d:` included; `/from-stdin` prompts for the domain), never on a
   command line. Nothing in the container env.
5. Foreground: a loop that runs `xfreerdp3 /v:127.0.0.1 /u:$USER /f -clipboard
   /cert:ignore /auto-reconnect` while gnome-shell is alive (grd is restarted if it
   dies: a client with the clipboard on aborts grd in its FUSE clipboard, and grd has no
   setting to turn that off, so external clients must use `-clipboard`). When gnome-shell exits (Log Out), the loop ends, `vnc-session` kills the rest
   and exits, `vncserver` exits, and the container stops as with every desktop.
6. It exports `USER`, `WAYLAND_DISPLAY`, Xwayland's `DISPLAY` (`:0`), `XAUTHORITY`
   (`$XDG_RUNTIME_DIR/.mutter-Xwaylandauth.*`; X clients fail without it) and
   `DBUS_SYSTEM_BUS_ADDRESS` in its own environment, so `d_exec -s` apps open on the
   Shell, not behind the bridge on `:1`. Once the Shell is up it runs
   `dbus-update-activation-environment` with them, or D-Bus-activated apps inherit
   `DISPLAY=:1` from `dbus-launch`. Screenshots are `scrot` on `:1` (installed);
   `gnome-screenshot` hangs on the Shell's interface.
7. gsettings override (`99_vnc-desktop.gschema.override`): lock off, `disable-lock-screen`,
   `idle-delay=0`, `always-show-log-out`, dash favourites Chrome/Files/Terminal; RDP
   `enable=true`, `view-only=false`.

**labwc session**: start.sh gets one branch: if `/usr/local/bin/vnc-wayland` exists, it
runs that in place of `vncserver :1 -fg …`, with websockify unchanged.
`vnc-wayland` is bash: `dbus-launch`, then `labwc` headless with
`wlr-randr --custom-mode $VNC_RESOLUTION`, then `wayvnc -r` on 0.0.0.0:5901. It exits when
labwc or wayvnc does, which is the same contract as `vncserver-wrapper`. Its child that
isn't `wayvnc` is the session. As built in Phase 2: renderer pixman (gles2 needs a DRM
FD); wayvnc logs in with user `$USER` + password (RA2 for TigerVNC 1.15, ARD for noVNC
1.6, no VncAuth, so older viewers without RA2 can't connect). The password comes from
`~/.config/tigervnc/passwd.plain` (mode 600, the full password, written by start.sh's first-boot
block only for vnc-wayland images), else from the decoded TigerVNC `passwd` (first 8
characters, e.g. nested). The TigerVNC `passwd` is still written, for `_d_wait_ready`
and `d_vnc`. Exit uses `LABWC_PID=$(pgrep -o -x labwc) labwc --exit`.
Packages: `labwc wayvnc wlr-randr grim wtype foot xwayland swaybg`. A `menu.xml` with
Terminal, Chrome, Exit (Exit ends labwc, so the container stops).
Why labwc and not sway: Arch's sway carries `cap_sys_nice=ep`, a file cap that breaks
under nested podman, and labwc was already proven headless on a render node for Omarchy.
aquamarine needs `xdg_wm_base` v6, which sway 1.12 doesn't offer.

**env.rc / tests** (in this branch's style: shellcheck clean, cases in `tests/test_env.sh`):
- `d_targets_ubuntu += gnomewl labwc`, plus `d_descs`.
- `d_rdp_ports0=([gnomewl]=7450)`: `d_run` adds `-p ${bind}$((7450+N)):3389` when
  `d_rdp=1` and the target has an entry (it respects `d_bind`). `d_rdp` runs `xfreerdp3`
  (or prints the line) with the password from `$d_home/.config/vnc-desktop/rdp-pass`.
  7450–7499 is free (7250/7300 were grok's and t3code's).
- `_d_session_sh`: also match `/bin/bash /usr/local/bin/vnc-wayland`, and skip `wayvnc`
  as well as `Xtigervnc|Xvnc`.
- `d_exec -s`: add `WAYLAND_DISPLAY` and `DISPLAY` to the environment it copies.
- `_d_wait_ready`: on labwc, `grim` succeeds, in place of the `xdotool` window check.
  gnomewl keeps `xdotool` (the bridge window on `:1` appears only after RDP connects).
- `tests/screenshot.sh`: a `grim` branch when `WAYLAND_DISPLAY` is set and there's no X
  screenshot tool.
- `tests/lock.sh`: Wayland branches. gnomewl: there is no ScreenShield without GDM, so
  `org.gnome.ScreenSaver.Lock`/`GetActive` fail with "ScreenShield was not provided":
  treat that error as "no lock possible" (ok) and any success of `Lock` as FAIL. Then
  Super+L (`xdotool` into the bridge, which RDP forwards) must leave the screen
  unchanged, and a `wtype`/`xdotool` text test into a Shell-side terminal must arrive. labwc: no locker is installed. Check that no
  `ext-session-lock` client exists, and type with `wtype` into foot.
- `d_test`'s `session_end` matches `vncserver exited` *or* the labwc wrapper's message
  (`start.sh` names `vnc-wayland`).

## 3. Phases

**Phase 1: answer the open questions in throwaway nested instances** (done: results in
`phase1/README.md`, with its "Changes to PLAN-cc-2.md's design"; nothing is wired
up yet). On a nested `vnc-desktop-ubuntu:gnome-2604`
instance, with packages added as root (`gnome-shell gnome-remote-desktop pipewire
wireplumber xwayland python3-dbus python3-gi openssl freerdp3-x11 gnome-settings-daemon
gnome-terminal nautilus`):
1. Shell with Xwayland: does it start? Which DISPLAY does it pick (`:1` is Xvnc's)? Do an
   X client and Chrome (both ozone modes) work? Do the Electron agent apps (Antigravity,
   OpenCode Desktop) work, over Xwayland and with `--ozone-platform-hint=auto`? They're the
   reason Xwayland matters. Claude Desktop stays `gnome`-only.
2. `gnome-session` without systemd: does it work at all? If not, which `gsd-*` daemons
   are needed for themes, keyboard and xsettings?
3. Is the mock logind needed, or does an empty bus do? (Keep the mock if in doubt.)
4. Bridge: full-screen `xfreerdp3 /from-stdin` on Xvnc `:1` against mirror-mode grd, then
   noVNC in Chrome. Check input including Super, the overview and the keyboard layout.
   Check Super+Space and the overview key through both viewers in a row (noVNC/VNC, then
   RDP): the Omarchy notes show Super+Space getting lost through nested viewers. With a
   second, external RDP client at the same time, does it mirror?
5. Clipboard: aim for a server-side fix, so that external clients with the clipboard on
   don't crash grd. Look for a grd setting that turns off clipboard redirection, and check
   whether `fusermount3` works in a top-level instance (`d_run` passes `/dev/fuse`; nested,
   it failed). The bridge's `-clipboard` and the grd restart are only the fallback.
6. Lock (`org.gnome.ScreenSaver.Lock`, Super+L) and Log Out → does gnome-shell exit?
7. Resource use per instance (Shell + grd + pipewire + Xvnc + bridge): RSS, CPU while idle
   and while in use, and `pids.current` against `pids.max` (KDE alone is ~550 threads).
8. labwc: headless pixman and gles2 with no `/dev/dri`; wayvnc RSA-AES auth from noVNC and
   from TigerVNC `vncviewer`; `wlr-randr` sets the size; grim, wtype, Xwayland, Chrome.
9. arm64: do `labwc`, `wayvnc`, `wlr-randr`, `grim` and `wtype` exist in Ubuntu 26.04
   arm64 (only freerdp3 and the GNOME packages are proven there)? Use `apt-cache policy` in
   a `vnc-desktop-ubuntu:browser-2604` container on the DGX Spark.
10. Optional: does labwc with pixman and no `/dev/dri` work on Debian 13 and Fedora 45 too
    (packages exist?), as a zero-GPU baseline for later stages.

**Phase 2: `labwc`** (the smaller change, and it proves the Wayland branch in start.sh
and the helpers): Containerfile, `vnc-wayland`, the start.sh branch, the env.rc/tests
changes above, `.containerignore` lines for new COPY sources. `d_test 1 labwc` passes all
checks. By hand: `vnc-pkg install`/`remove` of a small package works and `sudo -n true`
is still refused.
*Done 2026-11-26* (branch research/wayland-cc, amd64, nested in cc20u):
`container/labwc/Containerfile` (stage `ubuntu`), `container/vnc-wayland` (runs the image's
`vnc-session` = labwc on the headless backend, `wlr-randr` to `$VNC_RESOLUTION`, wayvnc on
5901; exits when either ends), the `start.sh` branch (and `passwd.plain`, the full password,
written on first boot for vnc-wayland images; else vnc-wayland decodes the TigerVNC `passwd`,
first 8 characters), `env.rc` (`labwc` target and description, `_d_session_sh`, `d_exec -s`
copies `WAYLAND_DISPLAY`/`DISPLAY`/`XAUTHORITY`, `_d_wait_ready` uses grim, `session_end`,
`d_vnc` logs in with `VNC_USERNAME`/`VNC_PASSWORD`, `d_novnc` names the user),
`tests/screenshot.sh` (grim), `tests/lock.sh` (Wayland mode: foot + wtype), unit tests in
`tests/test_env.sh`. `d_test 3 labwc`: all 18 checks ok (lock.sh in Wayland mode);
`d_test 5 lxqt` as a regression: all ok. By hand: `d_exec -s` starts Chrome on labwc as a
Wayland client; TigerVNC logs in with the decoded password and with the full first-boot
password, its first 8 characters and a wrong one are refused; `vnc-pkg` and `sudo` as
above. Runtime dir `/tmp/runtime-<uid>` (as Debian's gnome), socket `wayland-0`. Not done:
docs (Phase 4), arm64, the host.

**Phase 3: `gnomewl`**: Containerfile (sorted package `RUN` with the apt cache tail,
`mock-logind.py`, `vnc-session`, the gschema override with `glib-compile-schemas
--strict`, keyring writer), the rdp-pass step in start.sh, `d_rdp`/`d_rdp_ports0`, and the
lock.sh branch. `d_test 1 gnomewl` passes; checked by hand: `d_rdp=1` plus an external
`xfreerdp3`, no password in `podman inspect`, process environments or command lines, and
`vnc-pkg` working. Tested on amd64 and on the DGX Spark (arm64). Optionally on hwd23 with
`renderD128` by hand (two instances, `drm-engine-render` time in fdinfo, host desktop
unaffected).
*Done 2026-11-28 on amd64, nested in u26-gnome-cl-7401* (arm64 and the host not yet):
`container/gnomewl/` (`Containerfile` stage `ubuntu`; `vnc-session` from
`phase1/gnomewl-session`, which once everything is up execs itself as the bridge loop, so
its `/proc/<pid>/environ` has the Shell's `WAYLAND_DISPLAY`, `DISPLAY=:0`, `XAUTHORITY`
and `VNC_DISPLAY=:1` for `d_exec -s`; `mock-logind.py`, `mock-session-manager.py`;
`grd-set-credentials`, a libsecret helper (`gir1.2-secret-1`) that stores grd's keyring
item from stdin; gschema override with RDP `enable`/`view-only`), `start.sh` writes
`~/.config/vnc-desktop/rdp-pass` on first boot when the image has grd, `env.rc`
(`gnomewl` target and description, `d_rdp_ports0`, `d_rdp=1` publishing in `d_run`,
`d_rdp`, `d_exec -s` copies `VNC_DISPLAY`), `tests/lock.sh` bridge mode (xterm on the
Shell via Xwayland, keys with xdotool on `VNC_DISPLAY`, so they reach the Shell over RDP;
the ScreenShield-less `Lock` errors simply don't stop typing), unit tests. Results:
`d_test 1 gnomewl` all 17 checks ok; regressions `d_test 2 labwc lxqt` all ok. By hand:
the rdp password in no process's command line or environment, files mode 600; `d_rdp=1`
publishes 7451:3389, an external `xfreerdp3 /auth-only` through it logs in and a wrong
password is refused, the bridge keeps running; `Logout` on `org.gnome.SessionManager`
ends gnome-shell, the session and the container ("vncserver exited (status 0)");
`vnc-pkg install`/`remove` works, `sudo -n true` refused. Idle: 370 threads, ~1.35 GB RSS.
`d_rdp` itself (the host-side xfreerdp3) only ran in the unit test (no xfreerdp3 here).

**Phase 4: docs**: README (tables, the Wayland desktops, `d_rdp`), AGENTS.md (layout,
design decisions: gnomewl bridge and RDP password, labwc wayvnc auth, ports 7450+N),
`.agents/skills/add-desktop` (Wayland notes: no hyphen in names, lock check),
`docs/ubuntu/{gnomewl,labwc}.png` with `d_screenshots`.
*Done 2026-11-28*: README (distro table, file table, Images table, a "Wayland desktops"
section with RDP, ports note, Connect, `d_all` list), AGENTS.md (intro, layout incl.
`vnc-wayland` and `gnomewl/`, `d_rdp`, password files, Desktop specifics for both, RDP
ports), the add-desktop skill ("Wayland desktops"), `docs/README.md` and
`docs/ubuntu/{labwc,gnomewl}.png` (nested, so the prompt shows the nested name).

**Later, not in this plan**: labwc stages for Fedora/Arch; agent desktops on gnomewl
(`gnomewl-opencode` etc. work by name with no env.rc change; `claude` stays
`gnome`-only); GPU render-node opt-in; Omarchy.

## 4. Risks
- GNOME 50 headless without gnome-session may lack pieces (settings, portals): Phase 1
  decides how far gnomewl goes.
- The bridge encodes twice (RDP then VNC), all inside the container: it costs CPU, not
  bandwidth.
- wayvnc's user-name login differs from today's password-only VncAuth.
- grd in mirror mode needs the keyring. The plaintext keyring, `rdp-pass` and labwc's
  `~/.config/tigervnc/passwd.plain` (all mode 600) match the existing "no user password" choice, and
  they're plaintext-equivalent to the TigerVNC `passwd` file. AGENTS.md must name them.
- gnomewl is heavy: ~1.2 GB RSS and 300-370 threads per idle instance (Phase 1), well
  under `d_pids_limit`, but several at once add up.
- External RDP clients with the clipboard on drop every client for ~2 s (grd restart)
  until there's a server-side fix (freerdp-proxy3 `Clipboard=false` filter: its NLA to
  grd stalled in Phase 1).

## 5. Follow-ups from Phases 1 and 2
- labwc: run on the DGX Spark (arm64; packages confirmed from indexes only) and in a
  top-level (host) instance; docs (Phase 4).
- gnomewl: FUSE clipboard in a top-level instance (`/dev/fuse` passed; probably still
  fails without `CAP_SYS_ADMIN`); Super+Space through a real browser on noVNC;
  Antigravity over Xwayland; keyboard layouts through RDP.

## 6. Resuming
> Run labwc and gnomewl from research/wayland/PLAN-cc-2.md on the DGX Spark (arm64) and
> in a top-level instance (`d_test`, `d_rdp=1` with a real client), and record the results.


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

# Wayland Desktops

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

Runtime dir `/tmp/runtime-<uid>`, socket `wayland-0`, Xwayland on `:0`.
Target names never have a hyphen (`env.rc` reads `X-Y` as desktop `X` + agent `Y`).

## Detailed references (load only what you need)
- `references/labwc-hyprland.md` — `vnc-wayland`, `labwc`, wayvnc auth/HTTPS/restart loop,
  Arch `labwc-no-file-caps.hook` and `neatvnc-rebuild` (Apple DH), `hyprland` nested in
  labwc, Lua config, software cursors (`wayvnc_pointer.sh`), and `wtype` vs VNC binds.
- `references/gnomewl.md` — `gnomewl` `vnc-session` 6-step startup, `exec` env trick for
  `d_exec -s`, `grd-set-credentials`, FUSE clipboard trap, `d_rdp`, and `scrot`.
- `references/gpu-render-node.md` — `d_dri_render` (`auto` vs explicit node), vendor rules
  (Intel/AMD vs NVIDIA), nested passthrough, fd/fdinfo verification, and host notes.

## Secrets
Never put a password on a command line or in an environment: `/proc/*/cmdline` and
`environ` are checked. Pass it on stdin (`grd-set-credentials`, `xfreerdp3
/args-from:stdin`) or in a mode-600 file in the runtime dir (wayvnc). The plaintext
copies (`passwd.plain`, `rdp-pass`, the plaintext keyring, all mode 600) are as strong as
TigerVNC's `passwd`. Don't print them while debugging: mask with
`sed -E 's/[0-9a-f]{32}/<PW>/'` or similar.

## Testing (see also the `nested-testing` skill)
```bash
source ./env.rc
d_test 1 gnomewl labwc            # 18 checks each; add lxqt as an X regression
d_distro=archlinux d_dri_render=auto d_test 1 hyprland
d_target=gnomewl d_select 1; d_run; sleep 40
cat "$d_home/.cache/vnc-desktop/gnomewl/session.log"     # setup errors, bridge restarts
d_exec -s sh -c 'env | grep -E "^(DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|VNC_DISPLAY)="'
cp -r tests "$d_home/.t"; d_exec -s bash "/home/$d_user/.t/lock.sh"   # bridge mode
d_rdp=1 d_target=gnomewl d_run    # then an external client on 7450+N, clipboard off
d_exec -s gdbus call --session --dest org.gnome.SessionManager \
    --object-path /org/gnome/SessionManager --method org.gnome.SessionManager.Logout 1
                                  # container must exit ("vncserver exited")
```
- `d_test`'s "VNC server survives a client" check: RFB handshake on 5901 choosing Apple DH
  (30) when offered, comparing server PID before/after (catches crashes hidden by wayvnc's
  restart loop).
- No password leak: grep every `/proc/[0-9]*/{cmdline,environ}` in the instance for the
  contents of `rdp-pass` / `passwd.plain`.
- Without an RDP client on the parent, test the published port with
  `podman run --rm -i --network host --entrypoint xfreerdp3 localhost/vnc-desktop-ubuntu:gnomewl-2604 /args-from:stdin`
  and `/auth-only` (right password rc 0, wrong one fails).
- `pkill -f PATTERN` inside `podman exec sh -c '…PATTERN…'` kills that shell too: use a
  bracket (`'[g]nome-shell'`) or a separate exec.
- Resources: `ps -eo nlwp=` / `rss=` sums; nested instances share the parent's `pids.max`.

## Not done yet
- Does the FUSE clipboard work in a top-level instance? A top-level amd64 run.
- Real RDP client with `d_rdp=1`; Super+Space and other chords through noVNC in a real
  browser; Antigravity over Xwayland; keyboard layouts through RDP.
- `labwc` stages for Debian 13 (labwc 0.8.3) and Fedora 45 (labwc 0.20.2) — check `getcap`
  on their `labwc` binaries as on Arch. Arch: no sway (file cap).
- GPU: NVIDIA CDI on the DGX Spark (`--device nvidia.com/gpu=all`) is untried; AMD
  render nodes are untested (top-level Intel: `hyprland` on hwd23 passed).
- Arch `labwc`/`hyprland`: drop `neatvnc-rebuild` once Arch's neatvnc has `8057ec4`; Omarchy as a target.
- Dropped: KMS on vkms (host modprobe, root fakes, 1024x768, CPU anyway).

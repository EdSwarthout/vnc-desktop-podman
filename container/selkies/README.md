# Selkies Streaming Engine & Desktop Layer (`container/selkies/`)

Provides Selkies' self-contained glibc release bundle in two modes, while keeping Google
Chrome/Chromium, `uv`, Dropbear SSH, `vnc-pkg`, nested rootless Podman, and the
`cli-installers` / `user-files` overlays:

1. **Minimal target (`d_target=selkies`):** Selkies' own lightweight desktop shell
   (`selkies-desktop`) and window manager (`selkies-wm`) over `selkies session --desktop`,
   built on `browser` (`ubuntu`, `nvpt`, `nvjax`, `nvcdl`).
2. **Full-DE overlay (`d_selkies=1` / `d_build_selkies`):** Generic distro-aware
   `FROM ${BASE} AS overlay` stage applied onto any non-base desktop target (`desktops`,
   `lxqt`, `gnome`, `xfce`, `kde`, `labwc`, `nvpt`, `debian`, `fedora`, `archlinux`).
   - With **`d_selkies=0` (default):** `selkies-start.sh` execs
     `/usr/local/bin/sshd-start.sh` → `start.sh` immediately before touching `$HOME`, so
     TigerVNC/noVNC behavior is 100% unchanged.
   - With **`d_selkies=1`:** `selkies-start.sh` skips `Xtigervnc`/`websockify` and runs
     `selkies session --session=/usr/local/bin/vnc-session` (or `d_selkies_session`),
     enabling dynamic resize, multi-monitor, PulseAudio, and GPU hardware encoding on the
     full desktop (including `d_desktop=gnome|lxqt` and live `vnc-switch-desktop` on
     `desktops`).

## What it unlocks (vs. Phase 0 on `Xtigervnc`)

- **Patched XLibre `Xvfb`** with GPU glamor/DRI3 (Intel/AMD via `d_dri_render=auto` or
  NVIDIA via `d_selkies_gpu=1` / NGC `d_gpu`) and memfd `SELKIES-FRAMEBUFFER` for
  **`Lossless Paint-Over`** pixel-exact PNG tiles.
- **Intel VA-API & NVIDIA NVENC hardware encoding** out of the box on amd64
  (`intel-media-va-driver-non-free` / `libnvidia-egl-gbm1` / `libnvidia-egl-wayland1`).
- **GPU-accelerated Chrome/Chromium:** skips `--use-angle=swiftshader` when
  `selkies gpu-probe` reports `SELKIES_GPU_ACCELERATED=true` (and sets
  `--ozone-platform-hint=auto` on Wayland).
- **Audio (PulseAudio)**, dynamic resizing (`--enable-resize=true`), and multi-monitor
  (`--second-screen=true`). Microphone and webcam stay off by default. On LXQt images
  (including `desktops`), `selkies-start.sh` dynamically restores the volume plugin in an
  ephemeral `XDG_CONFIG_DIRS` overlay (`/run/user/$UID/selkies-xdg-config`, sibling of
  `$rdir` so `selkies session --runtime-dir` does not clear it) so audio control works
  under Selkies without breaking shared homes switched back to VNC.
- **Optional Wayland backend** (`d_selkies_wayland=1` → `SELKIES_WAYLAND=true`) for
  Wayland-capable targets such as `d_target=selkies` or `d_target=labwc`.

## Build and run

### Minimal `d_target=selkies`

```bash
source env.rc
d_target=selkies d_build

# Optional: pin a specific release or fallback pre-release tag (default is `main`,
# with automatic fallback to `1147a18` if GitHub API resolution fails):
d_target=selkies d_selkies_version=1147a18 d_build

# Intel / AMD GPU (recommended):
d_select 1; d_target=selkies d_dri_render=auto d_run

# NVIDIA GPU on Ubuntu (e.g. RTX 4090 NVENC / H.264 4:4:4; omit d_dri_render on hybrid hosts):
d_select 1; d_target=selkies d_selkies_gpu=1 d_run

# NVIDIA NGC distros (nvpt, nvjax, nvcdl; CDI managed via d_gpu):
d_distro=nvpt d_target=selkies d_build
d_select 1; d_distro=nvpt d_target=selkies d_gpu=auto d_run

# Open in browser (https://127.0.0.1:8901/ -> container port 6081):
d_target=selkies d_selkies

# Open in the native Rust client (windowed Ctrl+Alt+G grab, optional --seamless):
d_target=selkies d_selkies_client
d_target=selkies d_selkies_client --seamless
```

### Full-DE overlay (`d_selkies=1`)

Overlay ordering during `d_build` / `d_pull` is:
`target → cli-installers → selkies → user-files` (so editing dotfiles in `user_files/`
never invalidates the ~120 MB Selkies layer).

```bash
source env.rc

# Build or pull with the Selkies overlay attached:
d_target=desktops d_selkies=1 d_build
d_target=desktops d_selkies=1 d_pull

# Or overlay an existing local image directly:
d_target=desktops d_build_selkies

# Run GNOME Flashback or LXQt under Selkies (switch live with `vnc-switch-desktop`):
d_select 1; d_target=desktops d_selkies=1 d_desktop=gnome d_dri_render=auto d_run
d_select 1; d_target=desktops d_selkies=1 d_desktop=lxqt d_selkies_gpu=1 d_run

# Fall back to TigerVNC/noVNC on the same overlaid image:
d_select 1; d_target=desktops d_selkies=0 d_run

# Open browser or native Rust client:
d_target=desktops d_selkies=1 d_selkies
d_target=desktops d_selkies=1 d_selkies_client --seamless
```

*(Note: `d_selkies_wayland=1` is intended for Wayland-capable sessions such as
`d_target=selkies` or `d_target=labwc`; X11-only desktop targets like `desktops`, `lxqt`,
and `xfce` use the default X11 backend. For native GNOME Shell Wayland with direct Mutter
capture — bypassing `gnome-remote-desktop` and the RDP-in-VNC bridge — use `gnomewl`
below.)*

### Native GNOME Shell Wayland (`gnomewl` + `d_selkies=1`: GNOME 51 on Ubuntu 26.10, GNOME 50 on Ubuntu 26.04)

When `d_selkies=1` is enabled on `d_target=gnomewl`, `selkies-start.sh` hands off to
`/usr/local/libexec/vnc-desktop/selkies-gnomewl`, which starts headless `gnome-shell
--headless --wayland` with zero `wl_output`s so Selkies opens Mutter's own
`RemoteDesktop` + `ScreenCast` + `DisplayConfig` APIs (`PortalSession::open_mutter`)
directly — no `xdg-desktop-portal` consent dialog, no `gnome-remote-desktop`, no
`xfreerdp3` RDP bridge, and no `Xvnc`:

```bash
source env.rc

# Ubuntu 26.10 ("Stonking Stingray", GNOME 51):
d_distro=ubuntu2610 d_target=gnomewl d_selkies=1 d_build
d_select 1; d_distro=ubuntu2610 d_target=gnomewl d_selkies=1 d_dri_render=auto d_run
d_distro=ubuntu2610 d_target=gnomewl d_selkies=1 d_selkies_client --seamless

# Ubuntu 26.04 (GNOME 50) also works with the same direct Mutter path:
d_distro=ubuntu d_target=gnomewl d_selkies=1 d_build
d_select 1; d_distro=ubuntu d_target=gnomewl d_selkies=1 d_dri_render=auto d_run
```

`ubuntu2610` uses ports `7250+N` (VNC), `6430+N` (noVNC), `8250+N` (SSH), and `9250+N`
(Selkies HTTPS), and shares `apt-cache-ubuntu`. Setting `d_selkies=0` keeps the classic
RDP-in-VNC bridge unchanged.

### Ports and options

| Variable | Default | Meaning |
|----------|---------|---------|
| `d_selkies` | `0` | Set `1` to overlay Selkies on non-base/non-`selkies` targets during `d_build`/`d_pull` and launch `selkies session` in `d_run` (also enables `d_info`/`d_selkies`/`d_selkies_client`) |
| `d_selkies_session` | *(empty)* | Optional override for `--session=...` on overlaid targets (defaults to `/usr/local/bin/vnc-session`; set `desktop` for `selkies-desktop`) |
| `d_selkies_offset` | `2000` | Host port = `<VNC port> + offset` (`8901` for `N=1`) → container `6081` (clear of Open WebUI's `8080` in `d_pod` pods) |
| `d_selkies_wayland` | `0` | Set `1` to run Selkies' headless Wayland capture compositor (`SELKIES_WAYLAND=true`) |
| `d_selkies_mode` | `websockets` | `websockets`, `webtransport` (also publishes UDP), or `webrtc` |
| `d_selkies_encoder` | *(empty)* | Optional override (e.g., `h264enc`, `h265enc`, `vp9enc`, `av1enc`, `jpeg`) |
| `d_selkies_version` | *(empty → `main`, fallback `1147a18`)* | Optional `SELKIES_VERSION` override: `main` (newest passing build), `latest`, or an explicit release/pre-release tag (e.g., `1147a18`, `2.3.2`). `main` / `1147a18` include PR #959's `Super` keybind fix and `--seamless` support |
| `d_selkies_gpu` | `0` | Non-NGC distros only: `0` (off), `1` (require `--device nvidia.com/gpu=all`), or `auto` (use NVIDIA CDI when `/etc/cdi` or `/var/run/cdi` has `nvidia.com/gpu`). Leave `d_dri_render` off on hybrid Intel+NVIDIA hosts to isolate NVIDIA NVENC (H.264 4:4:4 + GLX/EGL/Zink). NGC distros (`nvpt`/`nvjax`/`nvcdl`) use `d_gpu` from `container/nvidia/env.rc` |

> **NVIDIA CDI host prerequisite (nested Podman):** The host CDI spec must omit the
> `disable-device-node-modification` hook (`NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification`
> in `/etc/nvidia-container-toolkit/nvidia-cdi-refresh.env`) — see `d_gpu` in
> `container/nvidia/env.rc`. `d_run` also appends `--group-add keep-groups` automatically
> (deduplicated against `d_dri_render` and `d_run_opts`) so rootless `--userns=keep-id`
> retains host `render` GID access to `/dev/dri/renderD*` (`0660 root:render`), even
> over SSH without a local console seat ACL.

Respects `d_bind`, `d_pod`, `d_ssh=1`, `d_novnc_cert`/`d_novnc_key`, and sequential shared
homes (`d_home_name`/`d_home_dir`). Passwords are stored only in mode-`600`
`~/.config/vnc-desktop/selkies-pass` (never in container env or command lines).

## `Super` key / system chords

- In the browser web client, `Super+PgUp`/`Super+PgDown` are captured only in **Gaming
  Mode (`Ctrl+Shift+X`)**, which also locks the pointer (host compositors may still
  intercept `Super` unless they honor shortcut inhibition).
- For **windowed `Super` parity with TigerVNC 1.16 (`Ctrl+Alt+G`)**, use Selkies' native
  Rust client (`selkies-client`), which uses X11 `XGrabKeyboard` / Wayland
  `zwp_keyboard_shortcuts_inhibitor_v1`. Install it on the host with
  `./docs/research/selkies/host-scripts/selkies-client-trial.sh --install` and connect
  with `d_target=selkies d_selkies_client` (or add `--seamless` for seamless windows).
  `Ctrl+Alt+G` toggles keyboard/pointer grab; `Ctrl+Shift+M` opens controls;
  `Ctrl+Shift+F` toggles fullscreen. On GNOME Wayland, the first `Ctrl+Alt+G` triggers
  the *"Allow inhibiting shortcuts"* modal (whose focus loss cancels the initial grab) —
  click **Allow** and press `Ctrl+Alt+G` once more (or run
  `WINIT_UNIX_BACKEND=x11 d_target=selkies d_selkies_client` to use XWayland
  `XGrabKeyboard`).
- **Exiting `--seamless` mode:** click the **handle tab** on the right edge of the
  screen (or click inside a remote seamless window and press **`Ctrl+Shift+M`**), then
  toggle the **Seamless** chip back to **Windowed** or click **Disconnect** (`Ctrl+C` in
  the launching terminal also exits the client cleanly).

## Licensing note

Selkies is MPL-2.0. The upstream release bundle links GPL-2.0+ `libx264`/`x265` for
software H.264/H.265 encoding, so this layer stays opt-in and out of published GHCR
images by default.

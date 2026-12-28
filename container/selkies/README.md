# Minimal Selkies Desktop Target (`d_target=selkies`)

Runs Selkies' own lightweight desktop shell (`selkies-desktop`) and window manager
(`selkies-wm`) over Selkies' self-contained glibc release bundle on top of the Ubuntu
26.04 `browser` stage — keeping Google Chrome, `uv`, Dropbear SSH, `vnc-pkg`, nested
rootless Podman, and the `cli-installers` / `user-files` overlays.

## What it unlocks (vs. Phase 0 on `Xtigervnc`)

- **Patched XLibre `Xvfb`** with GPU glamor/DRI3 (Intel/AMD via `d_dri_render=auto`) and
  memfd `SELKIES-FRAMEBUFFER` for **`Lossless Paint-Over`** pixel-exact PNG tiles.
- **Intel VA-API hardware encoding** out of the box on amd64 (`intel-media-va-driver-non-free`).
- **GPU-accelerated Chrome:** skips `--use-angle=swiftshader` when `selkies gpu-probe`
  reports `SELKIES_GPU_ACCELERATED=true` (and sets `--ozone-platform-hint=auto` on Wayland).
- **Audio (PulseAudio)**, dynamic resizing (`--enable-resize=true`), and multi-monitor
  (`--second-screen=true`). Microphone and webcam stay off by default.
- **Optional Wayland backend** (`d_selkies_wayland=1` → `SELKIES_WAYLAND=true`).

## Build and run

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

### Ports and options

| Variable | Default | Meaning |
|----------|---------|---------|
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
software H.264/H.265 encoding, so this target stays opt-in and out of published GHCR
images by default.

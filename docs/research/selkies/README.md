# Selkies Integration Plan for `vnc-desktop-podman`

> **Status:** Phase 0 **done** (#1 zero-repo trial + #2 `container/cli-installers/install_server_selkies`), **Phase 1a done & verified** (`d_target=selkies` Intel RPL-S X11 + Wayland `dmabuf` + `d_selkies_client`), **Phase 1b done & verified** (NVIDIA RTX 4090 X11 `DRI3` + Wayland `dmabuf` → `NVENC` + `H.264 4:4:4`, NGC stage aliases, completing the 4-way Intel/NVIDIA × X11/Wayland hardware matrix on branch `selkies`), **Phase 1c done & verified live** (`u26-desktops-6904` full-DE `d_selkies=1` overlay, GNOME Flashback + LXQt live switch, D-Bus activation fix, active LXQt volume control; **`u2610-gnomewl-7255`** native GNOME 51 Wayland on Ubuntu 26.10 verified live on both Intel RPL-S and RTX 4090); Phases **2** and **3** proposed.
>
> **Also in this directory:** [`plans-claude.md`](plans-claude.md) (initial independent notes) · [`host-scripts/`](host-scripts/README.md) (trial scripts, `selkies-client-trial.sh`, and `stream-test.html` benchmark).

## 1. Executive Summary

`vnc-desktop-podman` and `selkies` solve complementary layers of the containerized Linux desktop problem:

- **`vnc-desktop-podman`** (Apache 2.0) is a **rootless Podman workstation & AI-agent sandbox orchestration platform**. Its strengths are multi-distro and NVIDIA NGC container layering (`ubuntu`, `debian`, `fedora`, `archlinux`, `nvpt`, `nvjax`, `nvcdl`), strict security invariants (rootless `keep-id`, dynamic UID/GID, no general `sudo`, zero secret leakage in env/cmdlines, `flock`-enforced sequential shared `$HOME` volumes), **nested rootless Podman** in every image, key-only Dropbear SSH, `vnc-pkg`/`d_commit`, and `$HOME` installers for coding-agent CLIs and GUI apps. Its display transport is currently TigerVNC/noVNC (X11) and `wayvnc`/RDP (Wayland).
- **`selkies`** (MPL 2.0; optional GPL-2.0+ `libx264`/`x265` in default builds) is a **low-latency Rust remote-desktop streaming engine & desktop runtime** (`selkies`, `pixelflux`, `pcmflux`, `selkies-rtc`, `selkies-wm`, `selkies-desktop`, `pelorus`) with an embedded HTML5 WebCodecs client and pure-Rust native clients. Its strengths are 60–240 fps GPU/CPU video streaming over a **single HTTPS/WebSocket port** (plus opt-in WebTransport and WebRTC), GPU-accelerated X11 (patched XLibre `Xvfb`) and headless Wayland rendering, Opus audio + peripheral forwarding, dynamic multi-monitor/HiDPI, and built-in AI-agent control surfaces (Anthropic Computer Use API, MP4 recording, and Pelorus accessibility outlines).

**Core recommendation:** Do **not** rebase `vnc-desktop-podman` onto `ghcr.io/selkies-project/selkies/base`. Instead, consume Selkies' **self-contained release bundle** (`selkies-<ver>-<arch>-linux-gnu.tar.gz`, verified via `SHA256SUMS`) through `vnc-desktop-podman`'s existing `self-contained-layer` pattern (`container/selkies/`). This preserves 100% of `vnc-desktop-podman`'s rootless, multi-distro, NGC, nested-Podman, and secret-handling invariants while progressively unlocking GPU desktop rendering, hardware video encoding, audio, multi-monitor, and agent automation APIs.

---

## 2. Detailed Comparison: `vnc-desktop-podman` vs. `selkies`

| Dimension | `vnc-desktop-podman` | `selkies` |
|---|---|---|
| **Primary Scope** | Rootless Podman container orchestration, multi-distro/NGC image layering, nested Podman, `$HOME` agent/tool installers, sequential shared homes, pods. | High-performance Rust streaming server (`selkies`) + `pixelflux`/`pcmflux`/`selkies-rtc` libraries + embedded HTML5 client + native clients + reference desktop images. |
| **Display Transport** | RFB/VNC (`Xtigervnc`/`wayvnc`) + `websockify`/noVNC; optional `xfreerdp3` for `gnomewl`. 2D rectangle/Tight updates; poor for 3D/video/high-motion. | WebCodecs video over **single-port HTTPS/WebSockets** (default), plus opt-in WebTransport (QUIC) and WebRTC. H.264, H.265, VP8, VP9, AV1, JPEG; adaptive congestion control; paint-over refinement; lossless still PNG tiles. |
| **GPU Rendering & Video Encode** | X11 `Xvnc` is CPU-only (Chrome forces `--use-angle=swiftshader` in [`container/deb/Containerfile`](../../../container/deb/Containerfile)); NGC (`nvpt`/`nvjax`/`nvcdl`) uses NVIDIA CDI for CUDA compute, not GLX/DRI3/NVENC desktop streaming. Wayland (`labwc`/`gnomewl`/`hyprland`) uses Intel/AMD Mesa `/dev/dri/renderD*` only. | Full GPU rendering and hardware encoding on **NVIDIA** (NVENC + GLX/EGL/DRI3 + Zink), **Intel**, and **AMD** (VA-API + Mesa DRI3) on both X11 (patched **XLibre `Xvfb`**) and headless Wayland. CPU fallback uses shared-memfd `SELKIES-FRAMEBUFFER` dirty-tile capture. |
| **Audio & Peripherals** | None (LXQt removes the volume plugin in [`container/desktops/Containerfile`](../../../container/desktops/Containerfile) to avoid a broken icon). | PipeWire/PulseAudio Opus audio (10 ms frames + RFC 2198 RED), browser mic uplink, webcam (V4L2 interposer), gamepads (input interposer + `fake-udev`), MIDI, pen/tablet pressure, touch/trackpad mode. |
| **Multi-Monitor, DPI & Browser UX** | Single screen per instance; custom `novnc-kbd-lock.js` for fullscreen chords; plain-text VNC clipboard; no file transfer or browser printing. | Dynamic multi-monitor (4–8 pluggable RandR/Wayland outputs), live per-display HiDPI scaling, Gaming Mode (Keyboard + Pointer Lock), bidirectional text/image/rich clipboard, paced browser file manager + XDG portal file dialogs, browser PDF printing, session sharing (`#shared`, `#player2..4`), native Rust client (`selkies-client`). |
| **Distros & Desktops** | **4 distros + 3 NVIDIA NGC bases** (`ubuntu` 26.04, `debian` 13, `fedora` 45, `archlinux`, `nvpt`, `nvjax`, `nvcdl`), 10+ stock DEs, unified live-switchable `desktops` target, shared NFS-friendly package caches. | Reference images target Ubuntu 26.04 and Debian Trixie with `selkies-wm`/`selkies-desktop` (plus separate KDE images). **However**, its self-contained release bundle / `.deb` / `.rpm` / `.pkg.tar.zst` / AppImage requires only glibc (2.17+ x86_64, 2.28+ aarch64) and runs on all target distros. |
| **Rootless, Security & Secrets** | Strict rootless Podman (`--userns=keep-id`, dynamic `USERID`/`USER_UID`/`USER_GID`), **no general `sudo`** (only `nested-subids` + `vnc-pkg`), passwords never in env/cmdlines (`passwd.init` → deleted), `flock` sequential shared homes, nested rootless Podman, key-only Dropbear SSH. | Reference images use fixed UID `1000` (`ubuntu`), `fakeroot` + `sudo-root` + `selkies-privileged-files`, `s6-svscan`, env-var password default (`PASSWD=mypasswd`), no nested Podman, no SSH. *(The `selkies` binary itself is fully unprivileged and supports `--basic-auth-password-file` and Secure Mode tokens.)* |
| **AI Agent Surfaces** | Sandboxed execution of coding agents (`install_cli_*`, `install_app_*`), Chrome DevTools/Playwright MCP, nested Podman self-testing, NGC ML stacks. | Built-in **Anthropic Computer Use API** (`/api/computer-use` with `wait_for_change`), `/api/screenshot`, H.264+Opus **MP4 recording** (`/api/recording`), and **Pelorus** (AT-SPI accessibility tree → clickable screen coordinates). |
| **License** | Apache 2.0. | MPL 2.0; default release bundles link GPL-2.0+ `libx264`/`x265` (a copyleft-free `openh264` build profile exists using BSD OpenH264 + kvazaar + libvpx + SVT-AV1). |

---

## 2a. Functional & Platform Requirements

1. **`Super` key & system chords (e.g., `Super+PgUp` / `Super+PgDown`) MUST be supported:**
   - **Web client (`web/selkies-web-core/lib/input.ts`):** Browsers restrict `navigator.keyboard.lock()` to fullscreen, and Selkies' web client only requests Keyboard Lock in **Gaming Mode (`Ctrl+Shift+X`)**, not plain Fullscreen (`Ctrl+Shift+F`) — and Gaming Mode also locks the pointer. On Linux hosts, the desktop compositor/WM may still intercept `Super` chords unless it honors shortcut inhibition.
   - **Windowed `Super` parity with TigerVNC 1.16 (`Ctrl+Alt+G`):** To use `Super+PgUp`/`Super+PgDown` reliably in a normal window without pointer lock, keep **TigerVNC 1.16 (`d_vnc`)** available and/or add support for Selkies' **native Rust client (`selkies-client`)**, which uses X11 `XGrabKeyboard` and Wayland `zwp_keyboard_shortcuts_inhibitor_v1` (`crates/selkies-app/src/hold.rs`) with a configurable grab toggle (`Ctrl+Alt+G`). Add `selkies-client` integration (`d_selkies_client` / host install notes) as a follow-up.
2. **GPU hardware encoding across Intel/AMD iGPUs (VA-API) and NVIDIA discrete GPUs (e.g., RTX 4090 NVENC):**
   - **Intel VA-API (Ubuntu/Debian):** In addition to passing `/dev/dri/renderD*` (`d_dri_render=auto`), the container image must install `intel-media-va-driver-non-free` (or `intel-media-va-driver`) so `/usr/lib/x86_64-linux-gnu/dri/iHD_drv_video.so` is present; otherwise `pixelflux` falls back to CPU `x264` (`no VA driver initialized`).
   - **Hybrid hosts (Intel iGPU + NVIDIA discrete GPU, e.g., RTX 4090):** `d_dri_render=auto` only passes the Mesa Intel/AMD render node. Passing `--device nvidia.com/gpu=all` via NVIDIA CDI enables **NVENC** encoding (on NGC targets today, and optionally on standard Ubuntu `desktops`), with `SELKIES_AUTO_GPU` / `SELKIES_ENCODE_DRI` controlling GPU selection.
3. **Phase 0 empirical baseline (`u26-desktops-6901`, Selkies `2.3.2`, `hwd23`):**
   - **Initial software baseline:** Attached cleanly to `Xtigervnc` `:1` (`2216x1216` alignment with `--enable-resize=false`, preventing VNC resize fighting; browser `device_pixel_ratio=1.25` triggered `DPI 96 -> 120` under `--quarantine-xdg=targeted`). `XShm` + software `x264` encoded at ~`5.8–6.4 ms` (`0.1–0.9 ms` WebSockets RTT over CA-trusted `novnc.{crt,key}`).
   - **Intel VA-API enabled:** Installing `intel-media-va-driver-non-free` (`libigdgmm12` + `iHD_drv_video.so`) immediately unlocked **zero-copy `DRI3/VAAPI`** hardware encoding for **`h264` (`420-8`), `h265` (`420-8`, `420-10`, `444-8`, `444-10`, fullcolor), and `vp9` (`420-8`, `420-10`, `444-8`, `444-10`, fullcolor)** on `/dev/dri/renderD128` (`i915`, Intel RPL-S). Under `stream-test.html` (`2312x1336`, `H265` 4:2:0 8-bit `nv12`, `CRF 12`), VA-API encoded in **`3.96–4.54 ms`** (`0.066 ms` wire median) with `selkies` using only **`~1.0%` CPU**; source FPS topped out at ~`12.5 fps` solely because Chrome on `Xtigervnc` runs CPU SwiftShader (directly motivating GPU-backed XLibre `Xvfb` / `d_target=selkies`).
   - **4:4:4 chroma matrix observed on Linux Chrome:** Browser WebCodecs reported `fullColor` only for **`h264`**, while Intel VA-API offers 4:4:4 only for **`h265`/`vp9`** (so `h265`/`vp9` on Intel stays 4:2:0 in Chrome unless Chrome adds 4:4:4 decode for them). For crispest text: software `x264` (`h264` + 4:4:4) works today, **RTX 4090 NVENC** provides hardware `h264` 4:4:4, and **XLibre `Xvfb` / Wayland** unlocks `Lossless Paint-Over` PNG tiles on top of any 4:2:0 stream.
4. **Verified `d_target=selkies` & `selkies-client` findings (`hwd23`, Intel RPL-S + RTX 4090):**
   - **60 FPS Intel GPU milestone (`d_target=selkies`, `d_dri_render=auto`):** Locked **`60.2 FPS`** on `stream-test.html` (up from `12.5 fps` on SwiftShader `Xtigervnc`), `8.3 Mbps`, `1 ms` RTT, `7%` CPU, `27%` GPU, zero-copy `DRI3` → `VA-API` `VP9`, hardware browser decode (`NV12`, `1824×1310`). `chrome://gpu` confirmed full hardware acceleration (`Canvas`, `Compositing`, `Rasterization`, `Video Decode`, `WebGL`, `WebGPU` on `Mesa Intel(R) Graphics (RPL-S)` `GaneshGL`, 0 crashes; `--use-angle=swiftshader` dropped). PulseAudio `output` + `pcmflux` stereo Opus audio, live dynamic resize (`2352×1350 → 2554×1670`), and `video_lossless_still: true` all working.
   - **Native client (`selkies-client` / `d_selkies_client` / [`host-scripts/selkies-client-trial.sh`](host-scripts/selkies-client-trial.sh)):** Automatically combines host GPUs on `hwd23` — **RTX 4090 NVDEC** (`H.264`, **`H.265 4:4:4` 8/10-bit**) + **Intel VA-API** (`H.265`, `VP9`, `AV1` 8/10-bit) — unlocking hardware 4:4:4 decode that Linux Chrome WebCodecs lacks.
   - **`Super` key / `Ctrl+Alt+G`:** Confirmed Selkies `2.3.2`'s `selkies-wm` had bug PR **#959** (`affa3c3f`: ORing `Hyper_L` `Mod3` + `Super_L` `Mod4`, breaking all `Super+*` combos); fixed on `main` and verified on **`1147a18`** (`d_target=selkies` now defaults to `main` with automatic fallback to `1147a18`). On GNOME Wayland, the first `Ctrl+Alt+G` opens GNOME's *"Allow inhibiting shortcuts"* modal whose focus loss cancels the initial grab (`WindowEvent::Focused(false)`); clicking **Allow** and pressing `Ctrl+Alt+G` once more (or running `WINIT_UNIX_BACKEND=x11` for XWayland `XGrabKeyboard`) cleanly inhibits host `Super` and forwards `Super+*` (`Super+a`, `Super+Left`/`Right`, `Ctrl+Super+Right`) to the container.
   - **Seamless mode (`--seamless`):** Verified working on `main` (`1147a18`; not present in `2.3.2`). Exit via the right-edge handle tab or `Ctrl+Shift+M` → toggle **Seamless** chip back to **Windowed** / **Disconnect** (or `Ctrl+C` in the launching terminal).
   - **Wayland mode (`d_selkies_wayland=1`, verified live on `u26-selkies-6903`):** `/api/diagnostics` confirmed `backend: "wayland"`, `capture: "dmabuf"`, `zero_copy: true`, `renderer: "gl"`, `encoder: "VAAPI"` (`h264`, `Mesa Intel(R) Graphics (RPL-S)`, `/dev/dri/renderD128`), `1764×1454`, **`0.2 ms` RTT**, `throttled: false`. Container Chrome (`--ozone-platform-hint=auto`) ran its GPU process natively on Wayland (`--ozone-platform=wayland --render-node-override=/dev/dri/renderD128 --gpu-recent-crash-count=0`) alongside `Xwayland :0`, native Wayland clipboard (no polling), `selkies-desktop`, and PulseAudio.
   - **NVIDIA RTX 4090 (`d_selkies_gpu=1`, verified live on `u26-selkies-6903`):** `selkies gpu-probe` reported `NVIDIA GeForce RTX 4090/PCIe/SSE2 on /dev/dri/renderD129` (`SELKIES_GPU_ACCELERATED=true`, `SELKIES_GPU_GL_VENDOR=nvidia`, `__GLX_VENDOR_LIBRARY_NAME=nvidia`); `Xvfb :1` launched with `-glamor -dri /dev/dri/renderD129`; `/api/diagnostics` confirmed `capture: "DRI3"`, `zero_copy: true`, `encoder: "NVENC"`, **`0.7 ms` RTT**, and hardware NVENC for **`h264`** (`420-8`, **`444-8`** `fullcolor: true`), **`h265`** (`420-8`, `420-10`, **`444-8`**, **`444-10`** `fullcolor: true`), and **`av1`** (`420-8`, `420-10`). Rootless CDI finding: `--group-add keep-groups` (deduplicated against `d_dri_render` and `d_run_opts`, since Podman rejects duplicate `--group-add` options) is required alongside `--device nvidia.com/gpu=all` so `--userns=keep-id` preserves host `render` GID access to `/dev/dri/renderD129` (`0660`, including over SSH without a console seat ACL). `/proc/self/mountinfo` stayed clean (nested Podman `crun rootless=true` intact) and `sudo -n true` remained refused.
   - **NVIDIA RTX 4090 Wayland (`d_dri_render= d_selkies_gpu=1 d_selkies_wayland=1`, verified live on `u26-selkies-6903`):** Wayland (`wayland-1` + `Xwayland`), zero-copy `dmabuf` capture (`capture: "dmabuf"`, `zero_copy: true`), `NVENC` (`h264 4:4:4`, `h265 4:4:4 10-bit`, `av1`), **`0.2 ms` RTT**, valid RGBA PNG `/api/screenshot` (`3358x2018`), native Wayland Chrome GPU on RTX 4090 `renderD129` (0 crashes), clean `/proc/self/mountinfo` (nested `crun rootless=true` preserved), and `sudo -n true` refused.

   | GPU | Backend | Capture | Encoder | Chrome GPU | RTT |
   |---|---|---|---|---|---|
   | Intel RPL-S (`renderD128`) | X11 (`Xvfb -glamor`) | Zero-copy `DRI3` | `VAAPI` (`h264`, `h265` 4:4:4, `vp9` 4:4:4) | Intel GL (60.2 FPS, 0 crashes) | `1.0 ms` |
   | Intel RPL-S (`renderD128`) | Wayland (`wayland-1` + `Xwayland`) | Zero-copy `dmabuf` | `VAAPI` | Wayland Intel GL (0 crashes) | `0.2–0.4 ms` |
   | RTX 4090 (`renderD129`) | X11 (`Xvfb -glamor`) | Zero-copy `DRI3` | `NVENC` (`h264` 4:4:4, `h265` 4:4:4 10-bit, `av1`) | NVIDIA GL | `0.7 ms` |
   | RTX 4090 (`renderD129`) | Wayland (`wayland-1` + `Xwayland`) | Zero-copy `dmabuf` | `NVENC` (`h264` 4:4:4, `h265` 4:4:4 10-bit, `av1`) | Wayland RTX 4090 GL (`renderD129`, 0 crashes) | `0.2 ms` |

---

## 3. Architectural Decision & Invariant Alignment

### Why NOT rebase onto `ghcr.io/selkies-project/selkies/base`
- **UID/GID & rootless mismatch:** Selkies' base image bakes `ubuntu` (`1000:1000`) with `fakeroot` and `sudo-root`, conflicting with `vnc-desktop-podman`'s dynamic `USERID`/`USER_UID`/`USER_GID`, `--userns=keep-id`, and strict no-general-`sudo` invariant.
- **Distro & NGC loss:** Selkies' base images cover Ubuntu 26.04 and Debian Trixie only — excluding Fedora 45, Arch Linux, and the NVIDIA NGC base images (`nvpt`, `nvjax`, `nvcdl`).
- **Process supervisor & nested Podman:** Selkies' base uses `s6-svscan`, whereas `vnc-desktop-podman` relies on `--init` + `sshd-start.sh` → `start.sh` (ambient capability stripping via `setpriv`, `nested-subids`, `flock` home lock, and graceful window closing on `SIGTERM`).

### Chosen Architecture: Self-Contained `container/selkies/` Layer + Release Bundle
Selkies publishes a single self-contained glibc tarball (`selkies-<ver>-<arch>-linux-gnu.tar.gz`) carrying:
- `selkies` (with the HTML5 web client, `pixelflux`, `pcmflux`, and `selkies-rtc` linked in),
- patched **XLibre `Xvfb`** (GPU glamor/DRI3, pluggable RandR outputs, memfd `SELKIES-FRAMEBUFFER`),
- `Xwayland`, `xkbcomp`, `PulseAudio`, `dbus-daemon`, `CUPS`, `libglvnd`, and device interposers.

Consuming this bundle through a self-contained layer (`container/selkies/`, per [`.agents/skills/self-contained-layer/SKILL.md`](../../../.agents/skills/self-contained-layer/SKILL.md)) preserves every `vnc-desktop-podman` invariant:

| `vnc-desktop-podman` Invariant | How the Selkies Integration Preserves It |
|---|---|
| **Home is a volume** | Selkies binaries/bundle install into `/opt/selkies` (or `~/.local/opt/selkies` in Phase 0); runtime config/credentials/certs live in `~/.config/vnc-desktop/` and `/run/user/$UID`, initialized idempotently at boot. |
| **Zero secret leakage** | Pass `--basic-auth-password-file=~/.config/vnc-desktop/selkies-pass` (mode `600`, written from `passwd.init` alongside `passwd`, then `passwd.init` deleted). Never pass `SELKIES_BASIC_AUTH_PASSWORD` or `PASSWD` in container env or argv. |
| **No general root** | No `sudo-root`, no `fakeroot`, no setuid changes. Selkies, XLibre `Xvfb`, and PulseAudio all run purely as `$USERID`. |
| **Dynamic user/UID/GID & `amd64`/`arm64`** | Uses `uname -m` (`x86_64`/`aarch64`) for the bundle download and `$USERID` / `$(id -u)` at runtime; zero hardcoded `ed` or `ubuntu`. |
| **Nested rootless Podman** | Ambient caps remain stripped via `setpriv --inh-caps=-all --ambient-caps=-all`; `nested-subids`, `/dev/fuse`, `/dev/net/tun`, and `unmask=/proc/*` remain untouched. |
| **Self-contained layer** | All build/runtime hooks live in `container/selkies/` (`Containerfile`, `selkies-start.sh`, `env.rc`, `README.md`, sourced near the end of top-level [`env.rc`](../../../env.rc)). |
| **Pod compatibility (`d_pod`)** | Selkies ports are appended to `d_podrun_opts` (not `d_run_opts`), so [`container/pod/env.rc`](../../../container/pod/env.rc) automatically publishes them on the pod. |

### Layering Overview

```mermaid
flowchart TD
    Browser["ubuntu browser stage\n(Chrome, uv, SSH, nested podman)"]
    SelkiesTarget["Phase 1a: d_target=selkies (Done)\n(container/selkies/ · selkies session --desktop\nXLibre Xvfb or Wayland dmabuf)"]
    DE["Existing DE Targets\n(desktops/lxqt/gnome/nvpt\nubuntu/debian/fedora/arch)"]
    Overlay["Phase 1c: d_selkies=1 Overlay (Proposed)\n(selkies session --session=<DE>\nreuses container/selkies/)"]
    CLI["container/cli-installers/\n(Phase 0: install_server_selkies\nad-hoc side-by-side Xtigervnc)"]
    UserFiles["container/user-files/\n(optional user_files.tar)"]

    Env["container/selkies/env.rc\n(d_target=selkies, d_selkies_wayland,\nd_selkies_version, d_selkies, d_selkies_client,\nport VNC+2000 -> 6081)"]
    Pod["container/pod/env.rc\n(d_pod shares published ports)"]
    GPU["GPU Passthrough\n(d_dri_render Intel/AMD VA-API + GL\nPhase 1b: d_gpu NVIDIA NVENC + Zink)"]

    Browser --> SelkiesTarget --> CLI --> UserFiles
    DE --> Overlay --> UserFiles
    Env -->|"wraps d_build, d_run, d_info"| SelkiesTarget
    Env -->|"wraps d_build, d_run, d_info"| Overlay
    Env -->|"adds -p to d_podrun_opts"| Pod
    GPU -->|"DRI3 / dmabuf / NVENC"| SelkiesTarget
    GPU -->|"DRI3 / dmabuf / NVENC"| Overlay
```

---

## 4. Phased Implementation Plan

### Phase 0: Zero-Repo-Change Trial & `$HOME` Prototype *(Done)*

**Goal:** Validate Selkies streaming on the existing `Xvnc` display (which already exposes the `MIT-SHM`, `DAMAGE`, `XFIXES`, `XTEST`, and `RANDR` extensions Selkies' fallback X11 capture requires) with zero repo changes first, and enforce a clear **go/no-go gate** before modifying Containerfiles or `env.rc`.

1. **Zero-repo-change trial (go/no-go gate) *(Done)*:**
   - Verified on `u26-desktops-6901` with host `127.0.0.1:8901` → container port `6081` (clear of Open WebUI's `8080` in `d_pod` pods).
   - Latest stable release tag is **`2.3.2`** (no `v` prefix; `selkies-2.3.2-<arch>-linux-gnu.tar.gz`, verified against `SHA256SUMS`; `v2.3.1` returned 404).
   - Host helpers and `stream-test.html` 60 fps HTML5 Canvas benchmark archived under [`host-scripts/`](host-scripts/README.md).
2. **`$HOME` installer ([`container/cli-installers/install_server_selkies`](../../../container/cli-installers/install_server_selkies)) *(Done)*:**
   - Packaged the unpack/verify flow as `install_server_selkies` following the `install_<type>_<name>` and run-from-anywhere invariants (auto-covered by [`tests/shellcheck.sh`](../../../tests/shellcheck.sh) via `container/cli-installers/install_*`).
   - Downloads `selkies-<ver>-<arch>-linux-gnu.tar.gz` (`x86_64`/`aarch64`), verifies `SHA256SUMS`, installs atomically into `~/.local/opt/selkies/`, symlinks `~/.local/bin/selkies`, creates mode-`600` `~/.config/vnc-desktop/selkies-pass` if absent, and writes `~/.local/bin/selkies-server` (`--start`, `--stop`, `--status`, `--gpu-probe`, `--autostart`, `--uninstall`).
   - Confirmed VA-API active (`h264`, `h265`, `vp9`), HTTPS `401`/`200` + valid PNG `/api/screenshot`, zero secret leakage, clean `--stop`/`--start` lifecycle, and clean `--uninstall` preserving `selkies-pass`.
   - *Design decision:* `install_server_selkies` cleanly covers ad-hoc side-by-side `Xtigervnc` streaming on any existing image, so a separate image-level side-by-side VNC overlay layer is no longer needed.
   - *Expected limitation of Phase 0:* Because `Xtigervnc` owns `:1`, OpenGL apps (including Chrome) remain CPU-rendered on SwiftShader, `Lossless Paint-Over` is unavailable, and there are no pluggable multi-monitor RandR outputs.

---

### Phase 1 (Consolidated): Native `selkies session` Backend (`container/selkies/`)

**Goal:** Deliver full-speed GPU rendering (60–240 fps, zero-copy VA-API/NVENC, `Lossless Paint-Over`, dynamic resize, multi-monitor, audio) by running `selkies session` natively instead of maintaining a separate side-by-side VNC overlay or hand-rolled `vnc-selkies` launcher.

*Why Phases 1 and 2 were consolidated:*
- Ad-hoc side-by-side `Xtigervnc` streaming is already solved by Phase 0's `install_server_selkies`, without duplicating `selkies-start.sh` codepaths or fighting VNC resize/SwiftShader limits.
- `selkies session` natively manages `dbus-daemon`, `PulseAudio`, `selkies gpu-probe` (including rootless NVIDIA EGL/Vulkan/GBM loader files), patched XLibre `Xvfb` **or** zero-copy `dmabuf` Wayland + `Xwayland`, dynamic resize, multi-monitor, and `Lossless Paint-Over` for both `--desktop` and `--session=<DE>` — replacing the previously planned `vnc-selkies` wrapper and `labwc`-only `SELKIES_WAYLAND_HOST_DISPLAY` bridge.

#### 1a. Minimal `d_target=selkies` Target + `d_selkies_client` *(Done)*
- Implemented in [`container/selkies/`](../../../container/selkies/README.md) ([`Containerfile`](../../../container/selkies/Containerfile), [`selkies-start.sh`](../../../container/selkies/selkies-start.sh), [`env.rc`](../../../container/selkies/env.rc)) using `selkies session --desktop` (`selkies-wm` + `selkies-desktop`) on top of `browser` (port `6081` → host `<VNC>+2000`, `intel-media-va-driver-non-free` on `amd64`, GPU-aware Chrome wrapper, `d_selkies` and `d_selkies_client` launchers).
- **Verified on Intel RPL-S (`hwd23`):**
  - **X11 (`d_dri_render=auto`):** Locked **60.2 FPS** on `stream-test.html`, `8.3 Mbps`, `1 ms` RTT, `7%` CPU, `27%` GPU, zero-copy `DRI3` → `VA-API` `VP9`, hardware Chrome decode/GL, PulseAudio stereo Opus, dynamic resize, and `video_lossless_still: true`.
  - **Wayland (`d_selkies_wayland=1`, live on `u26-selkies-6903`):** Zero-copy `dmabuf` → `VA-API` `h264`, `renderer: "gl"`, `0.2 ms` RTT, native Wayland Chrome GPU process (`--ozone-platform=wayland --render-node-override=/dev/dri/renderD128`), `Xwayland :0`, native Wayland clipboard (no polling), and PulseAudio.
- Defaults to Selkies **`main`** (newest passing GitHub release/pre-release sorted by `published_at`), with automatic fallback to **`1147a18`** (includes PR #959 `Super` keybind fix and `--seamless` support) and `d_selkies_version=<tag>` override.
- Host helper [`host-scripts/selkies-client-trial.sh`](host-scripts/selkies-client-trial.sh) installs and launches `selkies-client` (`SHA256SUMS`-verified, zero argv passwords, dual-GPU **RTX 4090 NVDEC** `H.265 4:4:4` + **Intel VA-API** decode, windowed `Ctrl+Alt+G` `Super` grab, and `--seamless` mode).

#### 1b. NVIDIA GPU / RTX 4090 NVENC Support *(Done)*
- Added driver-independent NVIDIA EGL/GL/Vulkan/DRI3 runtime libraries (`libnvidia-egl-gbm1`, `libnvidia-egl-wayland1`, `libegl1`, `libgl1`, `libgles2`, `libvulkan1`, `libx11-xcb1`, `libxcb-dri3-0`, `libxcb-present0`) and `nvpt`/`nvjax`/`nvcdl` stage aliases in [`container/selkies/Containerfile`](../../../container/selkies/Containerfile).
- Added `d_selkies_gpu=0|1|auto` in [`container/selkies/env.rc`](../../../container/selkies/env.rc) for non-NGC distros, registered `selkies` in `d_targets_nvpt`/`nvjax`/`nvcdl` (CDI managed via `container/nvidia/env.rc`'s `d_gpu`), and appended deduplicated `--group-add keep-groups` whenever NVIDIA CDI is attached so rootless `--userns=keep-id` retains host `render` GID access to `/dev/dri/renderD*` (even over SSH without a console seat ACL).
- **Verified live on RTX 4090 (`u26-selkies-6903`):** Both X11 (`Xvfb -glamor -dri /dev/dri/renderD129` → zero-copy `DRI3` → `NVENC`, `0.7 ms` RTT) and Wayland (`wayland-1` + `Xwayland` → zero-copy `dmabuf` → `NVENC`, `0.2 ms` RTT, `3358x2018` RGBA PNG, native Wayland Chrome on `renderD129` with 0 crashes) verified with `h264` `420-8`/**`444-8`**, `h265` `420/444` `8/10-bit`, and `av1` `420` `8/10-bit`, `/proc/self/mountinfo` clean, and `sudo -n true` refused.

#### 1c. Full-DE Selkies Overlay (`d_selkies=1` on `desktops` / other DEs & distros) *(Done & verified live on `u26-desktops-6904`)*
- Refactored [`container/selkies/Containerfile`](../../../container/selkies/Containerfile) with a distro-aware `FROM ${BASE} AS overlay` stage (Ubuntu/Debian/NGC `apt-get`, Fedora `dnf`, Arch `pacman`, optional vendor package checks, GPU-aware Chrome/Chromium wrappers) that `FROM overlay AS ubuntu` (`d_target=selkies`) now inherits from directly.
- Made [`container/selkies/selkies-start.sh`](../../../container/selkies/selkies-start.sh) dual-mode:
  - When `d_selkies=0` (default), it execs `/usr/local/bin/sshd-start.sh` → `/usr/local/bin/start.sh` immediately before touching `$HOME` (100% unchanged VNC/noVNC behavior).
  - When `d_selkies=1` (`VNC_DISPLAY_BACKEND=selkies`), it runs `selkies session --session="/usr/local/bin/selkies-start.sh --run-session $sess"` (default `/usr/local/bin/vnc-session`, or `d_selkies_session`), calling `dbus-update-activation-environment --all` once display/audio are up so D-Bus-activated apps (`gnome-terminal` / `org.gnome.Terminal`) inherit `DISPLAY`, `XAUTHORITY`, `PULSE_SERVER`, and `XDG_RUNTIME_DIR`.
  - Dynamically restores LXQt's volume plugin via an ephemeral `/run/user/$UID/selkies-xdg-config/lxqt/panel.conf` overlay on `XDG_CONFIG_DIRS` (sibling of `--runtime-dir`, which `selkies session` empties at start) while PulseAudio/PipeWire is active, so switching shared homes back to VNC leaves `/etc/xdg/lxqt/panel.conf` clean.
- Updated [`container/selkies/env.rc`](../../../container/selkies/env.rc) (`d_selkies=0|1`, `d_selkies_session`, `d_build_selkies`, `d_pull`/`d_build` hooks, `d_run`/`d_info`/`d_selkies`/`d_selkies_client`, `d_pod_create` guard) and ordered [`env.rc`](../../../env.rc) so overlays run `target → cli-installers → selkies → user-files`.
- **Verified live on `u26-desktops-6904` (`d_target=desktops d_selkies=1 d_dri_render=auto`, Intel RPL-S):**
  - GNOME Flashback + LXQt live switching via `vnc-switch-desktop`, working `gnome-terminal` via `--run-session` D-Bus activation sync, and active LXQt panel volume control (`pipewire-pulse` → `pcmflux`, `/etc/xdg/lxqt/panel.conf` untouched for VNC).
  - Streamed `3756×2120` (GNOME) / `3112×1748` (LXQt), **`60.1 FPS`** on `stream-test.html`, full hardware `chrome://gpu` (Canvas, Compositing, OpenGL, Rasterization, Video Decode, WebGL/2, WebGPU), zero-copy `DRI3` → `VAAPI` (`1.8 ms` RTT), `sudo -n true` refused, zero `VNC_PASSWORD` leakage, and nested `crun rootless=true`.
- **Native GNOME 51 Wayland (`d_distro=ubuntu2610 d_target=gnomewl d_selkies=1`, done & verified live on `u2610-gnomewl-7255`):**
  - Added [`container/gnomewl/env.rc`](../../../container/gnomewl/env.rc) (registers `ubuntu2610` on `docker.io/library/ubuntu:26.10`, ports `7250+N` / `6430+N` / SSH `8250+N` / Selkies `9250+N`, shared `apt-cache-ubuntu`), [`container/gnomewl/selkies-gnomewl`](../../../container/gnomewl/selkies-gnomewl) (launches headless `gnome-shell --headless --wayland` with zero `wl_output`s so Selkies uses `PortalSession::open_mutter` directly against Mutter's `RemoteDesktop` + `ScreenCast` + `DisplayConfig` APIs — no RDP bridge, no `Xvnc`), `pipewire-pulse`, and `FROM ubuntu AS ubuntu2610` in [`container/gnomewl/Containerfile`](../../../container/gnomewl/Containerfile).
  - Verified live on `u2610-gnomewl-7255` (`GNOME Shell 51.0`, Mutter dynamic virtual monitor `Meta-0`, `3750×2120 @ 1.25×` fractional HiDPI, **`0.3 ms` RTT**, `pipewire-pulse` + `pcmflux` stereo Opus `128 kbps`, `Xwayland :0` clipboard bridge, zero `Xtigervnc`/`gnome-remote-desktop`/`xfreerdp3`, `sudo -n true` refused, zero `VNC_PASSWORD` leakage, nested `crun rootless=true`):
    - **Intel RPL-S (`renderD128`, `d_dri_render=auto`):** zero-copy `dmabuf` → **`VAAPI`** (`h264`, `h265` 4:4:4 10-bit, `vp9` 4:4:4 10-bit), native Wayland Chrome (`ANGLE Intel Mesa 26.2.4`, full Canvas/Compositing/Rasterization/Video Decode/WebGL/WebGPU/WebGPU interop hardware acceleration).
    - **RTX 4090 (`renderD129`, `d_dri_render= d_selkies_gpu=1`):** zero-copy `dmabuf` → **`NVENC`** (`h264` 4:4:4, `h265` 4:4:4 10-bit, `av1` 10-bit), native Wayland Chrome (`ANGLE NVIDIA RTX 4090 595.112.07`, full Canvas/Compositing/Rasterization/Video Decode/WebGL/WebGPU/WebGPU interop hardware acceleration), `5.0%` CPU / `19%` GPU.
  - **`selkies-client` auto-reconnect:** automatically reconnects across `d_run` (`--replace`) restarts — including Intel ↔ RTX 4090 GPU switches — because `$d_home` preserves the port, TLS cert, and `selkies-pass`.
  - *Minor upstream note:* `/api/screenshot` returns `Screenshot busy` while an active `wayland-host-display` Mutter stream is running.

---

### Phase 2: AI Agent Capabilities (Computer Use API, Recording & Pelorus MCP)

**Goal:** Expose Selkies' agent-focused control surfaces cleanly for both in-container and host-orchestrated AI agents.

1. **Anthropic Computer Use API (`d_computer_use=1`):**
   - On first boot, generate a 32-byte random token into mode-600 `~/.config/vnc-desktop/computer-use-token` (never in container env; pass via a wrapper or token file — verify if Selkies supports a token file or read inside the container process only after stripping `VNC_PASSWORD` and clearing parent env).
   - Bind with `--computer-use-bind=127.0.0.1:8081` (or publish to `127.0.0.1:<VNC+2100>` when `d_computer_use=1`, or reach from pod sidecars via `d_pod`).
   - Enables structured `screenshot`, `zoom`, `mouse_move`, `click`, `type`, `key`, and `wait_for_change` actions over HTTP JSON — complementing `chrome-devtools-mcp` and replacing fragile `xdotool` scripting.
2. **MP4 Session Recording (`d_rec_start`, `d_rec_stop`, `d_rec_status`):**
   - Add lightweight helpers in `container/selkies/env.rc` calling `/api/recording` to record agent runs, demos, or failing `d_test` sessions as fragmented H.264+Opus `.mp4` files saved directly in `$d_home/Desktop/` (or `$d_test_dir`).
3. **Pelorus Accessibility Outlines & MCP Server (`d_pelorus=1`):**
   - Opt-in `--pelorus` support so coding/GUI agents can query compact AT-SPI accessibility outlines with exact click coordinates alongside visual screenshots. Selkies `main` also added an **MCP server** for Pelorus desktop tools (commit `86a2e665`), which can be registered directly alongside `chrome-devtools-mcp`.

---

### Phase 3: Verification, CI, Licensing & Dashboard Integration

1. **Build Context & Static Checks:**
   - `!container/selkies/selkies-start.sh` in `.containerignore` and registration of `container/selkies/{env.rc,selkies-start.sh}` + `host-scripts/*.sh` in [`tests/shellcheck.sh`](../../../tests/shellcheck.sh) *(Done for 1a)*.
   - Run `bash tests/doc_paths.sh` after updating `README.md`, `docs/README.md`, `AGENTS.md`, and `.agents/skills/runtime-and-env/SKILL.md`.
2. **Unit Tests ([`tests/test_env.sh`](../../../tests/test_env.sh)):**
   - `d_target=selkies` port calculation (`<VNC port> + 2000`), `d_bind`, `webtransport` UDP, `d_pod`, `d_selkies_version`, `d_selkies_client` cert pinning, `d_selkies_gpu=1` / bad-value rejection, `--group-add keep-groups` deduplication, `nvpt` build/run, and re-source idempotency/reset *(Done for 1a–1b)*.
   - Add tests for Phase 1c (`d_selkies=0` leaves `d_build`/`d_pull`/`d_run` unchanged; `d_selkies=1` overlay ordering: target → `cli-installers` → `selkies` → `user-files`).
3. **End-to-End Integration Checks (`d_test`):**
   - Selkies HTTPS endpoint answers on `127.0.0.1:<port>` and `[::1]:<port>`.
   - `/api/screenshot` (authenticated with `selkies-pass`) returns a valid PNG.
   - Zero password leakage in `podman inspect` and `/proc/[0-9]*/environ`.
   - `sudo -n true` remains refused.
   - Nested rootless Podman (`tests/tests.sh`) and no-screen-lock (`tests/lock.sh`) continue to pass.
   - When GPU is attached (`d_gpu=1` or `d_dri_render=auto`), `selkies gpu-probe` reports active hardware rendering/encoding.
4. **Licensing Hygiene & GHCR Distribution:**
   - Keep `container/selkies/` **opt-in and out of published GHCR images by default**, since upstream Selkies release bundles link GPL-2.0+ `libx264`/`x265`.
   - Document clearly in `README.md` / `docs/README.md` that Selkies is MPL-2.0 and upstream release bundles include GPL-2.0+ `libx264`/`x265`.
   - If publishing prebuilt Selkies-enabled images to GHCR later where GPL-free binaries are desired, build Selkies from source with pixelflux's `openh264` Cargo feature instead of `gpl` (yielding MPL-2.0 + BSD OpenH264/kvazaar/libvpx/SVT-AV1).
5. **Host Dashboard Integration ([Plan 03](../../plans/03-host-dashboard.md)):**
   - Add a **Selkies** native-tab launch button (`window.open("https://127.0.0.1:" + port, "selkies-" + d_name)`) alongside `d_novnc`, `d_vnc`, and `d_rdp`, plus recording status and `selkies gpu-probe` telemetry in the instance card.

---

## 5. Risks, Gotchas & Open Decisions

| Topic | Consideration / Mitigation |
|---|---|
| **VNC ↔ Selkies resize fighting** | Ad-hoc side-by-side VNC stays in `install_server_selkies` with `--enable-resize=false`. Native `selkies session` (Phase 1a/1c) skips `Xtigervnc` completely, so `--enable-resize=true` works without conflicts. |
| **Container port collision in `d_pod`** | Selkies' default port `8080` clashes with Open WebUI in shared-net pods (`d_pod=webui`). Use container port **`6081`** (beside noVNC's `6080`) mapped to host `<VNC> + 2000` (`8901–9749`). |
| **TigerVNC 8-char password truncation** | `~/.config/tigervnc/passwd` stores at most 8 characters. Save the full password into mode-600 `~/.config/vnc-desktop/selkies-pass` from `passwd.init`; existing homes supply `VNC_PASSWORD` once when first enabling Selkies. |
| **Secret handling for `SELKIES_COMPUTER_USE_TOKEN`** | Unlike Basic Auth (`--basic-auth-password-file`), check whether Selkies supports a token file for `--computer-use-token`; if not, pass it only via a wrapper reading the mode-600 file in-process (never via `podman run -e` so `podman inspect` stays clean) and consider contributing `--computer-use-token-file` upstream. |
| **Bundle size (~120 MB) & GPL encoders** | Keeping Selkies opt-in and out of published GHCR images avoids ~120 MB image bloat, avoids invalidating base/desktop layer caches, and keeps published GHCR images free of GPL `x264`/`x265`. |
| **Shared home compatibility across VNC ↔ Selkies** | Because `selkies` writes `Xft.dpi` / `~/.Xresources` / `~/.xsettingsd` when DPI changes, verify switching a `d_home_name=work` home back from Selkies to TigerVNC (`96` DPI) does not leave oversize fonts; `--quarantine-xdg=targeted` or resetting DPI on VNC boot can prevent drift. |
| **Podman 4.9 / NVIDIA NGC CDI quirks** | On Ubuntu 24.04 NGC hosts using `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes`, test `selkies gpu-probe` and NVENC inside `nvpt` to confirm `/dev/dri/renderD*` group permissions and `/dev/nvidia-modeset` visibility without breaking nested Podman. |
| **First target to validate** | Phase 0, **1a** (Ubuntu Intel X11 60.2 FPS + Wayland `dmabuf`), and **1b** (Ubuntu RTX 4090 X11 `DRI3` + Wayland `dmabuf` → `NVENC` + `H.264 4:4:4`) are **done**, completing the 4-way Intel/NVIDIA × X11/Wayland hardware matrix. Next: **Phase 1c** (`desktops` / `nvpt` overlay via `selkies session --session=<DE>`). |

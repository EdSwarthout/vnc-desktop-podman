# Selkies Integration Plan for `vnc-desktop-podman`

> **Status:** Phase 0 **done** (#1 zero-repo trial + #2 `container/cli-installers/install_server_selkies`), minimal **`d_target=selkies` desktop target + `d_selkies_client` / `selkies-client-trial.sh` done & verified** on Intel GPU + GNOME Wayland (branch `selkies`, default `main` with fallback to `1147a18`); Phases 1, 2 full-DE backend, 3, and 4 remain proposed.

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
| **Self-contained layer** | All build/runtime hooks live in `container/selkies/` (`Containerfile`, `selkies-start.sh`, `vnc-selkies`, `env.rc` sourced at the end of top-level [`env.rc`](../../../env.rc)). |
| **Pod compatibility (`d_pod`)** | Selkies ports are appended to `d_podrun_opts` (not `d_run_opts`), so [`container/pod/env.rc`](../../../container/pod/env.rc) automatically publishes them on the pod. |

### Layering Overview

```mermaid
flowchart TD
    Base["Existing Target Image\n(ubuntu/debian/fedora/arch/nvpt/nvjax/nvcdl\n+ desktop or unified desktops)"]
    CLI["Overlay: container/cli-installers/\n(install_app_*, install_cli_*, install_server_selkies)"]
    Selkies["Overlay: container/selkies/\n(/opt/selkies bundle + selkies-start.sh + vnc-selkies)"]
    UserFiles["Overlay: container/user-files/\n(optional user_files.tar)"]

    Env["container/selkies/env.rc\n(d_selkies=1, d_display=vnc|selkies,\nd_selkies helper, port VNC+2000 -> 6081)"]
    Pod["container/pod/env.rc\n(d_pod shares published ports)"]
    GPU["GPU Passthrough\n(d_gpu NVIDIA CDI / d_dri_render Mesa)"]

    Base --> CLI --> Selkies --> UserFiles
    Env -->|"wraps d_run, d_build, d_pull"| Selkies
    Env -->|"adds -p to d_podrun_opts"| Pod
    GPU -->|"Phase 1: NVENC/VA-API encode\nPhase 2: +DRI3/glamor/Zink render"| Selkies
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
   - *Expected limitation of Phase 0:* Because `Xtigervnc` owns `:1`, OpenGL apps (including Chrome) remain CPU-rendered on SwiftShader, `Lossless Paint-Over` is unavailable, and there are no pluggable multi-monitor RandR outputs.

---

### Phase 1: Self-Contained `container/selkies/` Overlay Layer (Side-by-Side Transport)

**Goal:** Provide first-class, opt-in `d_selkies=1` support on any target image while keeping `d_vnc` and `d_novnc` fully functional side by side — adding video streaming, audio, and optional GPU video encoding without modifying `start.sh`.

1. **Create `container/selkies/Containerfile`:**
   - Overlay pattern matching `container/cli-installers/Containerfile` and `container/user-files/Containerfile`:
     - `ARG BASE=...`, `ARG SELKIES_VERSION=2.3.1`, `FROM ${BASE} AS selkies`.
     - Downloads and verifies `selkies-${SELKIES_VERSION}-<arch>-linux-gnu.tar.gz` into `/opt/selkies`, symlinks `/usr/local/bin/selkies`.
     - Copies `container/selkies/selkies-start.sh` to `/usr/local/bin/selkies-start.sh` and sets `CMD ["/usr/local/bin/selkies-start.sh"]` (chaining into `/usr/local/bin/sshd-start.sh` → `/usr/local/bin/start.sh` so Dropbear SSH and existing boot behavior remain intact).
2. **Create `container/selkies/selkies-start.sh`:**
   - Strips ambient caps first (`setpriv --inh-caps=-all --ambient-caps=-all`).
   - Never creates `~/.bashrc` (so `start.sh`'s `/etc/skel` seeding still runs).
   - When `VNC_SELKIES=1`:
     - **Full-length password capture:** TigerVNC's `~/.config/tigervnc/passwd` truncates passwords to 8 characters, so before chaining to `start.sh`, save the full password from `passwd.init` into mode-600 `~/.config/vnc-desktop/selkies-pass` (leaving `passwd.init` intact for `start.sh` to convert and delete; existing homes supply `VNC_PASSWORD` once when first enabling Selkies).
     - **Audio before session start:** Start the bundled PulseAudio (or PipeWire + `pipewire-pulse`) with an `output` sink in `$XDG_RUNTIME_DIR/pulse` and export `PULSE_SERVER` + `ALSA_CONFIG_PATH` *before* chaining to `start.sh`, so `vnc-session` and all desktop apps inherit audio automatically.
     - **Supervised Selkies loop:** Wait for `/tmp/.X11-unix/X1` and the noVNC certificate (`novnc.{crt,key}` or `novnc-self.{crt,key}`), then supervise `selkies` in a bounded restart loop (max 5 quick failures in 10 s, mirroring [`container/sshd/sshd-start.sh`](../../../container/sshd/sshd-start.sh)), closing fd 9 (`9>&-`) so it never holds `.home.lock`. A Selkies crash never takes down the desktop.
     - **Safe-by-default flags:** Listen on container port **`6081`** (HTTPS only, reusing noVNC's cert), `--basic-auth-password-file`, `--enable-resize=false` (avoids fighting TigerVNC clients over `:1` resolution; overridable), and keep `--microphone-enabled=false`, `--webcam-enabled=false`, and remote commands off by default.
     - **Phase 1 GPU video encoding:** When `d_gpu` (NVIDIA NGC) or `d_dri_render` (Intel/AMD) is passed in, Selkies uses NVENC or VA-API for hardware **video encoding** with automatic CPU fallback (note: OpenGL apps on `Xvnc` still render on CPU until Phase 2).
   - Ends with `exec /usr/local/bin/sshd-start.sh "$@"` (or `/usr/local/bin/start.sh` if `sshd-start.sh` is absent).
3. **Create `container/selkies/env.rc`** (sourced at the end of [`env.rc`](../../../env.rc), before `container/pod/env.rc` so `d_pod` sees its ports):
   - Register user variables in `_d_layer_vars`:
     - `d_selkies` (default `0`; opt-in for both build and run).
     - `d_selkies_offset` (default `2000`: maps host port `<VNC port> + 2000` → `8901–9749` → container **`6081`**, avoiding any clash with VNC `6901–7749`, noVNC `6081–6879`, RDP `7451–7499`, SSH `7901–8749`, and Open WebUI's `8080` inside `d_pod` pods).
     - `d_selkies_mode` (default `websockets`; optional `webtransport` also publishes UDP on the same host port; `webrtc` opt-in).
     - `d_selkies_encoder` (optional override, e.g. `h264enc`, `vp9enc`, `av1enc`, `jpeg`).
     - `d_selkies_resize` (default `0` in side-by-side Phase 1 mode to avoid VNC resize fights; `1` in Phase 2 native backend mode).
   - Add `d_build_selkies` (rebuilds `localhost/$_d_image:$_d_tag` in place with `container/selkies/Containerfile`), and wrap `d_build`/`d_pull` (guarded by `_d_selkies_in_build` so only top-level targets get the overlay when `d_selkies=1`, after `cli-installers` and before `user-files`).
   - Wrap `d_run`: when `d_selkies=1`, append `-p "${bind}${port}:6081"` (and `/udp` for `webtransport`) to `d_podrun_opts` and `-e VNC_SELKIES=1` (+ mode/encoder/resize env vars) to `d_run_opts`. Ensure `_d_vnc_password` also writes `passwd.init` when an existing home lacks `selkies-pass` (requiring `VNC_PASSWORD` once so the full non-8-char-truncated password is saved).
   - Wrap `d_info` to print the Selkies port when `d_selkies=1`.
   - Add `d_selkies` (or `d_selkies_open`): opens `https://127.0.0.1:<port>` via `xdg-open` (and prints the LAN `https://$(hostname):<port>` URL when not nested).

---

### Phase 2: Native Selkies Display Backend (GPU XLibre `Xvfb`, Multi-Monitor, Wayland)

**Goal:** Unlock Selkies' full performance (60–240 fps GPU rendering + zero-copy NVENC/VA-API encoding, pluggable multi-monitor RandR, HiDPI, lossless still PNGs) by allowing Selkies' bundled display stack to replace `Xtigervnc` when `d_display=selkies`.

1. **Create `container/selkies/vnc-selkies` (display backend launcher):**
   - Selected by `d_display=selkies` (`-e VNC_DISPLAY_BACKEND=selkies`; `d_display=vnc` remains default for backward compatibility, and `d_display=selkies` skips starting `Xtigervnc` and `websockify`).
   - **X11 mode (default):**
     - Starts Selkies' bundled patched **XLibre `Xvfb`** on `:1` with `-s 0 -dpms`, `XAUTHORITY=/tmp/.Xauthority` (same MIT cookie + `-ac` convention as [`container/vncserver-wrapper`](../../../container/vncserver-wrapper)), and presets initial resolution from `${VNC_RESOLUTION:-1440x900}` via `selkies resize`.
     - Preserves `vncserver-wrapper`'s **`_graceful_stop` `SIGTERM` handler** (gracefully closing Chrome/Electron windows before tearing down the X server on `podman stop`).
     - Starts Selkies' bundled **PulseAudio** in `$XDG_RUNTIME_DIR/pulse` (`PULSE_SERVER=unix:$XDG_RUNTIME_DIR/pulse/native`), exports `PULSE_SERVER` and `ALSA_CONFIG_PATH` into `/usr/local/bin/vnc-session`, and runs `xsettingsd` for live DPI updates.
     - Starts `selkies` on port **`6081`** with `--quarantine-xdg=off`, `--enable-resize=true` (safe now that no VNC client competes on `:1`), `--second-screen=true`, `--video-lossless-still=true` (crisp pixel-exact text for IDEs/terminals), `--audio-enabled=true`, `--microphone-enabled=false`, `--webcam-enabled=false`, and `--basic-auth-password-file`.
     - If either the desktop session or `selkies` exits, stops the other and exits the container (matching `start.sh`'s `wait -n` lifecycle contract).
   - **Wayland path (two incremental steps):**
     - *Step 2a — Existing `labwc` host capture:* Attach Selkies to the existing `labwc` compositor via `SELKIES_WAYLAND_HOST_DISPLAY` (holding off on `gnomewl` and `hyprland` until `labwc` is solid).
     - *Step 2b — Native Selkies Wayland compositor (`d_selkies_wayland=1` → `SELKIES_WAYLAND=true`):* Uses Selkies' own headless capture compositor + `Xwayland` (`--wayland`), offering a single unified GPU/CPU Wayland path across distros without `wayvnc` or `gnome-remote-desktop` RDP bridging.
2. **Full GPU Rendering Wiring (NVIDIA NGC & Intel/AMD):**
   - Run `selkies gpu-probe` inside `vnc-selkies` at boot to detect GPU rendering/encoding capabilities automatically:
     - **NVIDIA NGC (`nvpt`, `nvjax`, `nvcdl` with `d_gpu=auto|1`):** Upgrades Phase 1's NVENC-only encoding to full **GLX/EGL/DRI3/Zink GPU rendering + zero-copy NVENC** on XLibre `Xvfb`. Verify host CDI config in [`container/nvidia/env.rc`](../../../container/nvidia/env.rc) exposes `/dev/nvidia-modeset`, `libnvidia-encode.so.1`, and GBM libs while keeping `NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification` (required for nested Podman).
     - **Intel / AMD (`d_dri_render=auto` or `/dev/dri/renderD*`):** Upgrades Phase 1's VA-API encoding to full **Mesa DRI3 + glamor GPU rendering** on X11 as well as Wayland (currently `d_dri_render` in [`env.rc`](../../../env.rc) only accelerates Wayland compositors).
   - **Update Browser & Electron GPU Wrappers:**
     - Extend the `google-chrome-stable` wrapper in `container/{deb,nvidia,fedora,archlinux}/Containerfile` (and `$HOME` Electron wrappers) so `--use-angle=swiftshader` is omitted not only on Wayland with a non-NVIDIA render node, but also when `VNC_GPU_GL=1` is exported by `vnc-selkies` after a successful `selkies gpu-probe`.
   - **Restore Desktop Audio Controls:**
     - For LXQt in [`container/desktops/Containerfile`](../../../container/desktops/Containerfile), only hide the volume plugin when no PulseAudio socket is active (or keep it enabled in Selkies images).
3. **Minimal `d_target=selkies` Desktop Target *(Done)*:**
   - Implemented in [`container/selkies/`](../../../container/selkies/README.md) ([`Containerfile`](../../../container/selkies/Containerfile), [`selkies-start.sh`](../../../container/selkies/selkies-start.sh), [`env.rc`](../../../container/selkies/env.rc)) using Selkies' built-in `--desktop` (`selkies-wm` + `selkies-desktop`) on top of `browser` (port `6081` → host `<VNC>+2000`, `intel-media-va-driver-non-free` on `amd64`, GPU-aware Chrome wrapper, `d_selkies` and `d_selkies_client` launchers).
   - Defaults to Selkies **`main`** (newest passing GitHub release/pre-release sorted by `published_at`), with automatic fallback to **`1147a18`** (includes PR #959 `Super` keybind fix and `--seamless` support) and `d_selkies_version=<tag>` override.
   - Host helper [`host-scripts/selkies-client-trial.sh`](host-scripts/selkies-client-trial.sh) installs and launches `selkies-client` with `SHA256SUMS` verification and zero argv password handling.

---

### Phase 3: AI Agent Capabilities (Computer Use API, Recording & Pelorus)

**Goal:** Expose Selkies' agent-focused control surfaces cleanly for both in-container and host-orchestrated AI agents.

1. **Anthropic Computer Use API (`d_computer_use=1`):**
   - On first boot, generate a 32-byte random token into mode-600 `~/.config/vnc-desktop/computer-use-token` (never in container env; pass via a wrapper or token file — verify if Selkies supports a token file or read inside the container process only after stripping `VNC_PASSWORD` and clearing parent env).
   - Bind with `--computer-use-bind=127.0.0.1:8081` (or publish to `127.0.0.1:<VNC+2100>` when `d_computer_use=1`, or reach from pod sidecars via `d_pod`).
   - Enables structured `screenshot`, `zoom`, `mouse_move`, `click`, `type`, `key`, and `wait_for_change` actions over HTTP JSON — complementing `chrome-devtools-mcp` and replacing fragile `xdotool` scripting.
2. **MP4 Session Recording (`d_rec_start`, `d_rec_stop`, `d_rec_status`):**
   - Add lightweight helpers in `container/selkies/env.rc` calling `/api/recording` to record agent runs, demos, or failing `d_test` sessions as fragmented H.264+Opus `.mp4` files saved directly in `$d_home/Desktop/` (or `$d_test_dir`).
3. **Pelorus Accessibility Outlines (`d_pelorus=1`):**
   - Opt-in `--pelorus` support so coding/GUI agents can query compact AT-SPI accessibility outlines with exact click coordinates alongside visual screenshots.

---

### Phase 4: Verification, CI, Licensing & Dashboard Integration

1. **Build Context & Static Checks:**
   - Add `!container/selkies` to `.containerignore`.
   - Register `container/selkies/env.rc`, `container/selkies/selkies-start.sh`, and `container/selkies/vnc-selkies` in [`tests/shellcheck.sh`](../../../tests/shellcheck.sh) (0 warnings; `container/cli-installers/install_server_selkies` is already auto-covered via `container/cli-installers/install_*`).
   - Run `bash tests/doc_paths.sh` after updating `README.md`, `docs/README.md`, `AGENTS.md`, and `.agents/skills/runtime-and-env/SKILL.md`.
2. **Unit Tests ([`tests/test_env.sh`](../../../tests/test_env.sh)):**
   - Port calculation (`<VNC port> + 2000`), `d_bind` prefixing, `webtransport` UDP publishing, `d_pod` pod creation compatibility.
   - `d_selkies=0` leaves existing `d_build`/`d_pull`/`d_run` behavior completely unchanged.
   - Double-sourcing `env.rc` (`source env.rc; source env.rc`) produces no double-wrapped functions or duplicate array entries.
   - `d_selkies=1` overlay ordering: target chain → `cli-installers` → `selkies` → `user-files`.
3. **End-to-End Integration Checks (`d_test`):**
   - Selkies HTTPS endpoint answers on `127.0.0.1:<port>` and `[::1]:<port>`.
   - `/api/screenshot` (authenticated with `selkies-pass`) returns a valid PNG.
   - Zero password leakage in `podman inspect` and `/proc/[0-9]*/environ`.
   - `sudo -n true` remains refused.
   - Nested rootless Podman (`tests/tests.sh`) and no-screen-lock (`tests/lock.sh`) continue to pass.
   - When GPU is attached (`d_gpu=1` or `d_dri_render=auto`), `selkies gpu-probe` reports active hardware rendering/encoding.
4. **Licensing Hygiene & GHCR Distribution:**
   - Keep `container/selkies/` **opt-in (`d_selkies=0`) and out of published GHCR images by default**, since upstream Selkies release bundles link GPL-2.0+ `libx264`/`x265`.
   - Document clearly in `README.md` / `docs/README.md` that Selkies is MPL-2.0 and upstream release bundles include GPL-2.0+ `libx264`/`x265`.
   - If publishing prebuilt Selkies-enabled images to GHCR later where GPL-free binaries are desired, build Selkies from source with pixelflux's `openh264` Cargo feature instead of `gpl` (yielding MPL-2.0 + BSD OpenH264/kvazaar/libvpx/SVT-AV1).
5. **Host Dashboard Integration ([Plan 03](../../plans/03-host-dashboard.md)):**
   - Add a **Selkies** native-tab launch button (`window.open("https://127.0.0.1:" + port, "selkies-" + d_name)`) alongside `d_novnc`, `d_vnc`, and `d_rdp`, plus recording status and `selkies gpu-probe` telemetry in the instance card.

---

## 5. Risks, Gotchas & Open Decisions

| Topic | Consideration / Mitigation |
|---|---|
| **VNC ↔ Selkies resize fighting (Phase 1)** | Running TigerVNC and Selkies concurrently on `:1` lets clients fight over screen resolution. Default `--enable-resize=false` (`d_selkies_resize=0`) in side-by-side Phase 1 mode and enable `--enable-resize=true` by default only in Phase 2 (`d_display=selkies`). |
| **Container port collision in `d_pod`** | Selkies' default port `8080` clashes with Open WebUI in shared-net pods (`d_pod=webui`). Use container port **`6081`** (beside noVNC's `6080`) mapped to host `<VNC> + 2000` (`8901–9749`). |
| **TigerVNC 8-char password truncation** | `~/.config/tigervnc/passwd` stores at most 8 characters. Save the full password into mode-600 `~/.config/vnc-desktop/selkies-pass` from `passwd.init`; existing homes supply `VNC_PASSWORD` once when first enabling Selkies. |
| **Secret handling for `SELKIES_COMPUTER_USE_TOKEN`** | Unlike Basic Auth (`--basic-auth-password-file`), check whether Selkies supports a token file for `--computer-use-token`; if not, pass it only via a wrapper reading the mode-600 file in-process (never via `podman run -e` so `podman inspect` stays clean) and consider contributing `--computer-use-token-file` upstream. |
| **Bundle size (~120 MB) & GPL encoders** | Keeping Selkies opt-in (`d_selkies=0`) and out of published GHCR images avoids ~120 MB image bloat, avoids invalidating base/desktop layer caches, and keeps published GHCR images free of GPL `x264`/`x265`. |
| **Shared home compatibility across VNC ↔ Selkies** | Because `selkies` writes `Xft.dpi` / `~/.Xresources` / `~/.xsettingsd` when DPI changes, verify switching a `d_home_name=work` home back from Selkies to TigerVNC (`96` DPI) does not leave oversize fonts; `--quarantine-xdg=targeted` or resetting DPI on VNC boot can prevent drift. |
| **Podman 4.9 / NVIDIA NGC CDI quirks** | On Ubuntu 24.04 NGC hosts using `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes`, test `selkies gpu-probe` and NVENC inside `nvpt` to confirm `/dev/dri/renderD*` group permissions and `/dev/nvidia-modeset` visibility without breaking nested Podman. |
| **First target to validate** | Recommend proving **Phase 0 + Phase 1** on Ubuntu `lxqt` / Unified `desktops`, then proving **Phase 2** GPU/NVENC on `d_distro=nvpt d_target=desktops` (and Intel/AMD `d_dri_render=auto` on Ubuntu `desktops`). |

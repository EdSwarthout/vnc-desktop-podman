# Selkies Phase 0 Host Helper Scripts

Host-side helper scripts and an HTML5 streaming benchmark used for the Phase 0
Selkies trial described in [plans-agy.md](../plans-agy.md).

## Prerequisites

- The container forwards host `127.0.0.1:8901` to container port `6081` (for example,
  `d_podrun_opts=(-p 127.0.0.1:8901:6081)`). Port `6081` avoids clashing with `8080`
  (Open WebUI) in `d_pod` pods.
- Optional: `d_dri_render=auto` for Intel/AMD GPU nodes (Intel VA-API encoding on
  Ubuntu/Debian also requires `intel-media-va-driver-non-free` or
  `intel-media-va-driver` inside the container).
- Inside the container, Selkies is running on `https://0.0.0.0:6081` using
  `~/.config/vnc-desktop/novnc.{crt,key}` (or `novnc-self.{crt,key}`), a mode-`600`
  password file at `~/.config/vnc-desktop/selkies-pass`, and logging to
  `/tmp/selkies-trial/selkies.log`.

## Files

| File | Runs on | Purpose |
|------|---------|---------|
| `selkies-trial-open.sh` | Host | Prints local and LAN Selkies URLs and opens `https://127.0.0.1:<port>/` via `xdg-open`. |
| `selkies-trial-status.sh` | Host | Checks host TLS reachability, queries `/api/sessions` and `/api/diagnostics`, samples live 1 s CPU%/RSS deltas (`podman exec -i`), and tails `/tmp/selkies-trial/selkies.log`. |
| `selkies-trial-logs.sh` | Host | Streams `/tmp/selkies-trial/selkies.log` from the container via `podman exec`. |
| `selkies-client-trial.sh` | Host | Installs (`SHA256SUMS`-verified) and launches Selkies' native Rust client (`selkies-client`) for windowed `Ctrl+Alt+G` grab, `--decoders`, and `--seamless` testing. |
| `stream-test.html` | Container browser | Zero-dependency 60 fps HTML5 Canvas benchmark for motion, 4:4:4 chroma/1 px text, scrolling code, and full-motion encoder stress. |

## Usage

### Host helpers

```bash
# Open Selkies in your host browser (add --compare to also open noVNC side by side)
./docs/research/selkies/host-scripts/selkies-trial-open.sh --compare

# One-shot TLS, active session, CPU/RSS, encoder diagnostics, and log tail check
./docs/research/selkies/host-scripts/selkies-trial-status.sh

# Live polling every 2 seconds (runs independently of selkies-trial-logs.sh)
./docs/research/selkies/host-scripts/selkies-trial-status.sh --watch 2

# Stream the container trial log
./docs/research/selkies/host-scripts/selkies-trial-logs.sh

# Install the native Rust client (selkies-client) and list hardware decoders
./docs/research/selkies/host-scripts/selkies-client-trial.sh --install
./docs/research/selkies/host-scripts/selkies-client-trial.sh --decoders

# Connect to port 8903 (never passes passwords on argv; prints live TLS fingerprint)
./docs/research/selkies/host-scripts/selkies-client-trial.sh 8903
./docs/research/selkies/host-scripts/selkies-client-trial.sh --seamless 8903
```

Environment overrides:

| Script | Variables |
|--------|-----------|
| `selkies-trial-open.sh` | `SELKIES_PORT` (default `8901`; or positional arg), `NOVNC_PORT` (`6081`), `SELKIES_USER` (current user) |
| `selkies-trial-status.sh` | `CONTAINER` (`u26-desktops-6901`), `SELKIES_PORT` (`8901`), `SELKIES_USER` (current user) |
| `selkies-trial-logs.sh` | `CONTAINER` (`u26-desktops-6901`), `LINES` (`30`) |
| `selkies-client-trial.sh` | `SELKIES_CLIENT_DIR` (`~/.local/opt/selkies-client`), `SELKIES_CLIENT_BIN` (`~/.local/bin/selkies-client`), `SELKIES_CLIENT_TAG` (latest release with client), `SELKIES_PORT` (`8903`), `SELKIES_USER` (current user), `SELKIES_GRAB_SHORTCUT` (`Ctrl+Alt+G`) |

`selkies-trial-status.sh` locates `selkies-pass` through the container's mounted home
directory and passes credentials strictly over `curl -K -` stdin so no secret enters
command-line arguments or stdout.

### Streaming & crisp-text benchmark (`stream-test.html`)

Open `stream-test.html` as a **local `file://` URL inside the container's Chrome** (no
HTTP server needed) so the container renders it on `DISPLAY=:1` and Selkies / noVNC /
TigerVNC stream it out to the host:

```bash
google-chrome "file:///path/to/vnc-desktop-podman/docs/research/selkies/host-scripts/stream-test.html" &
```

Panels and keyboard shortcuts:

- **`1`** — **Split (All 4):** shows all four panels simultaneously.
- **`2`** — **Motion 60 fps:** sweeping bars, moving numbered blocks, orbiting clock hand,
  `60Hz ALT`, and `1Hz SYNC` flash box.
- **`3`** — **4:4:4 Chroma & Crisp 1 px Text:** `11px`–`14px` text and 1 px stripes /
  checkerboard on saturated complementary colors (cached offscreen so static pixels do
  not tax CPU rendering).
- **`4`** — **Scrolling Code:** smooth syntax-highlighted code feed for checking motion
  sharpness and Paint-Over recovery.
- **`5`** — **Full-Motion Stress:** animated gradient, moving grid, sine waves, and
  drifting cards with 1 px borders to stress bitrate, CPU%, and latency.
- **`Space`** — Pause/Play (pause to observe Paint-Over sharpening).
- **`F`** — Toggle fullscreen.
- Toolbar also includes a speed slider (`0.25x`–`3x`), optional `Audio Tick: OFF/ON`
  (1 Hz audio/visual sync pulse), and **`Record 5s WebM`** (`canvas.captureStream(60)` +
  `MediaRecorder`) to export a standalone `.webm` test clip.

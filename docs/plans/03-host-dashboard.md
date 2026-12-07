# Host Dashboard Plan (Run-Time & Build-Time Control Plane)

## 1. Motivation & Scope

As `vnc-desktop-podman` has grown to **7 distros** (`ubuntu`, `debian`, `fedora`, `archlinux`, `nvpt`, `nvjax`, `nvcdl`), **11 desktops**, **6+ agent layers**, **14 port blocks × 49 instances**, committed per-instance snapshots (`d_commit`), shared package caches, Dropbear SSH, and Wayland/GPU options, managing everything from shell variables (`d_distro=... d_target=... d_select N; d_run`) requires remembering port tables and running manual `podman ps` / `podman images` commands.

A **Host Dashboard** provides a single visual control plane on the host (and works identically inside a parent container managing nested instances!) covering both **Run Time** and **Build Time**:
- **Run Time:**
  - **noVNC Tabs:** Integrated multi-tabbed (and split/tiled!) workspace to view & switch across running desktops in one browser window, plus pop-out tabs.
  - **VNC / RDP / SSH Clients:** 1-click launch of native `d_vnc` (`vncviewer`), `d_rdp` (`xfreerdp3`), or host terminal `d_ssh` / `d_exec -it bash` without touching passwords.
  - **Container Management:** Create (`d_run_new` / custom slot), Start, Stop, Restart, Logs, `d_commit` (highlighting instances where `vnc-pkg` wrote `commit-requested`!), `d_uncommit`, and safe `d_rm`.
  - **Image Management:** Visual matrix of `distro × target` showing Local Built, GHCR Available (`d_pull`), Committed Instance Snapshots (with "Stale vs Rebuilt Base" badges!), image sizes, and 1-click Pull / Prune.
- **Build Time:**
  - Visual dependency DAG (`base → vnc → browser → <desktop> → <desktop>-<agent>`), build queue, live streaming build logs, package cache hit stats (`0 B / 412 MB` from shared `apt-cache-*`), and toggles for `d_build` vs `d_build_fresh` (`--pull=newer --no-cache`) and `d_user_files`.

---

## 2. Architecture Principles

1. **`env.rc` Remains the Single Source of Truth:**
   - Never duplicate port math, target tables, or `podman run` flags in Python/JS!
   - The backend queries `env.rc` directly via a lightweight read/action helper (`bash -c 'source ./env.rc && ...'`) so every self-contained extension (`container/nvidia/env.rc`, `container/grok/env.rc`, future layers) is **automatically discovered** by the dashboard with zero hardcoded tables.
2. **Zero-Secret-Leakage Invariant:**
   - Bind strictly to `127.0.0.1:${d_dash_port:-6070}` by default (with a per-run random CSRF/bearer session token or cookie so arbitrary web pages visited in the host browser cannot issue localhost POST requests to start/delete containers!).
   - **Never** send `VNC_PASSWORD`, `.env`, `passwd.plain`, or `rdp-pass` over the dashboard API or embed passwords in noVNC URLs (`?password=...` is forbidden because it leaks into browser history and process lists).
   - Native `d_vnc` and `d_rdp` are spawned **server-side** on the host by the local dashboard process (inheriting the host user's `$DISPLAY` / `$WAYLAND_DISPLAY`), passing credentials via file/stdin exactly as `env.rc` does today!
3. **Zero Heavy Build Step / Minimal Dependencies:**
   - **Backend:** Python 3 (`python3` is already on every Linux host and in every `base` stage) using either **stdlib `http.server` / `asyncio`** or **`uvicorn` + `FastAPI`** inside an isolated `uv run` script (`#!/usr/bin/env -S uv run --script` or pure Python 3 stdlib so it works completely air-gapped with 0 external packages!).
   - **Frontend:** Clean, fast single-page app in `dashboard/static/` (vanilla ES modules + CSS Grid, or lightweight vendored Preact/HTMX—no `node_modules` build required to run).
   - Launched via a new `d_dashboard` helper in `dashboard/env.rc` (sourced by `env.rc`).

---

## 3. Detailed Feature Design

### 3.1 Run-Time Module

```
+-----------------------------------------------------------------------------------+
| vnc-desktop-podman Dashboard   [host: workstation] [Nested: No] [+ New Instance]  |
| [ Workspace (noVNC Tabs) ]  [ Containers (4 up, 2 exited) ]  [ Images ] [ Builds ]|
+-----------------------------------------------------------------------------------+
| Tabs: [🟢 u26-gnome-agy-7201 x] [🟢 nvpt-gnome-agy-7601 *COMMIT* x] [⊞ Tile 2x2]  |
| Toolbar: [Open Native VNC] [Open SSH] [Commit (3 pkgs)] [Stop] [Pop-out ↗]        |
+-----------------------------------------------------------------------------------+
|                                                                                   |
|                   Embedded <iframe src="http://127.0.0.1:6381/vnc.html">          |
|                   (or 2x2 tiled grid of live running desktops)                    |
|                                                                                   |
+-----------------------------------------------------------------------------------+
```

1. **noVNC Tabbed & Tiled Workspace:**
   - Clicking **"Open in Tab"** on any running instance adds an `<iframe src="http://127.0.0.1:<novnc_port>/vnc.html?resize=remote&autoconnect=true">` (kept mounted in the DOM with `display: none` when switching tabs so VNC connections **do not disconnect** when you switch between desktops!).
   - **Tile Mode (1×2 or 2×2):** Watch multiple autonomous coding agents working side-by-side across containers in real time, then click one pane to maximize + focus keyboard!
   - **Remote LAN / HTTPS awareness:** If the user accesses the dashboard over an SSH tunnel or HTTPS proxy, automatically rewrite iframe URLs or offer `https://<host>:<port>/vnc.html` links (required for `labwc` Web Crypto auth).

2. **Native Client Launchers (`VNC`, `RDP`, `SSH`):**
   - **[Launch VNC Viewer]** → POST `/api/instances/<name>/vnc` → spawns detached `d_vnc` on the host desktop (`vncviewer` window pops up pre-authenticated!).
   - **[Launch RDP Viewer]** → POST `/api/instances/<name>/rdp` (shown when `gnomewl` has `d_rdp=1`) → spawns detached `d_rdp` (`xfreerdp3` via stdin auth).
   - **[Terminal / SSH]** → Copies `d_ssh` command, opens the user's host terminal emulator (`x-terminal-emulator` / `gnome-terminal` / `qterminal` -e `bash -ic "source env.rc; ... d_exec -it bash"`), or provides an optional in-browser xterm.js WebSocket terminal backed by `d_exec -it bash`!

3. **Container Management Table & Inspector:**
   - Discovers **all** `vnc-desktop` containers (`podman ps -a --format json`) AND unstarted existing home directories under `$d_dir` (`u26-*`, `nvpt*`, `home-*`)!
   - **Live Telemetry:** Polls `podman stats --no-stream --format json` every 3–5s when the Containers tab is open: CPU %, Memory RSS, **PIDs / `16384`** (crucial early-warning gauge before nested containers hit `EAGAIN` `pids.max`!), GPU badge (`nvidia.com/gpu=all` or `/dev/dri/renderD128`), and published ports (`VNC`, `noVNC`, `SSH`, `RDP`, `d_bind`).
   - **`vnc-pkg` Commit Integration:** Reads `$d_home/.config/vnc-desktop/{commit-requested,pkg.log,commit-done}` directly from the host filesystem! Shows a pulsing amber **`Commit Requested`** badge listing the exact packages installed inside the container, with a 1-click **[Commit Snapshot (`d_commit`)]** button (plus a toggle for background auto-commit equivalent to `d_commit_watch`).
   - **Create Instance Modal:** Dropdowns populated dynamically from `env.rc`:
     - Distro (`ubuntu`, `debian`, `fedora`, `archlinux`, `nvpt`, `nvjax`, `nvcdl`)
     - Target (grouped into *Stages*, *Desktops*, *Agent Desktops*)
     - Instance Slot (`Auto next free (d_run_new)` or `1..49` with live port-conflict preview)
     - Home (`Per-instance default` or `Shared Home: <dropdown/new>`)
     - Toggles: `d_ssh=1` (+ 1-click `d_ssh_enroll`), `d_gpu=auto|1|0`, `d_dri_render=auto`, `d_rdp=1`.

4. **Image Management Matrix:**
   - Grid with rows = Targets, columns = Distros:
     - **Green cell:** Built locally (`size`, `created age`).
     - **Blue cell:** Not local, but available on GHCR (`release-images.yml` / `release-nvidia-images.yml` targets) → 1-click **[Pull from GHCR (`d_pull`)]**.
     - **Gray cell:** Buildable locally → 1-click **[Build (`d_build`)]**.
   - **Committed Instance Snapshots Panel:** Lists every `<image>:<tag>-<port>` snapshot, links to its owning instance, flags **Stale Snapshot** when the base `<image>:<tag>` was rebuilt more recently (`built.Created > committed.Created`, matching `_d_run_image`'s check!), and offers `d_uncommit` + `podman image prune`.

### 3.2 Build-Time Module

1. **Interactive Layer DAG & Queue:**
   - Visualizes the build tree for the selected distro:
     `upstream base` → `base` → `vnc` → `browser` → `<desktop>` → `<desktop>-<agent>`
   - Clicking any node shows which parent layers are already cached vs missing and lets you trigger:
     - **Standard Build (`d_build`)**
     - **Fresh Rebuild (`d_build_fresh`: `--pull=newer --no-cache`)**
     - **User-Files Overlay (`d_build_user_files`)**
     - **Batch Build / Smoke Test (`d_test N <target>`)**
2. **Live Streaming Build Console & Cache Metrics:**
   - Server-Sent Events (SSE) endpoint `/api/jobs/<job_id>/stream` streams `d_build` output line-by-line to a dark ANSI-colorized log viewer, keeping build history in memory / `logs/dashboard/` even if you close and reopen the browser tab.
   - Parses `d_build`'s summary lines (`built in XmYs`, `apt downloaded/needed: 0 B/384 MB`) into a clean build summary card, plus shows shared package cache sizes (`du -sh $d_dir/apt-cache-*`).

---

## 4. Security Checklist (Non-Negotiable)

- **Bind `127.0.0.1` only** by default (`--host 127.0.0.1`). Remote access uses SSH port-forwarding (`ssh -L 6070:127.0.0.1:6070 host`).
- **Session / CSRF Token:** On startup, generate a 32-byte random token via `secrets.token_urlsafe(32)`, open `http://127.0.0.1:6070/#token=...` (fragment isn't sent in Referer headers; exchanged once into an `HttpOnly; SameSite=Strict` cookie + `X-CSRF-Token` header), and verify `Origin`/`Host` headers on every request (prevents DNS-rebinding and localhost CSRF attacks!).
- **Strict Parameter Validation:** Never interpolate user strings into `eval` or `bash -c`; pass distro, target, and slot `N` as positional argv (`$1`, `$2`, `$3`) validated against `env.rc`'s `_d_need_target` and `^[1-9][0-9]*$`.
- **No Secrets in Responses:** Filter/exclude `.env` and password files from every API response and directory listing.

---

## 5. Phased Implementation Plan

1. **Phase 1 — Self-Contained Backend & JSON State Bridge (`dashboard/`):**
   - Create `dashboard/bridge.sh` (sources `env.rc`, outputs JSON inventory of distros, targets, port tables, instances, homes, `commit-requested` flags, and images) + `dashboard/server.py` (pure Python 3 stdlib `ThreadingHTTPServer` + SSE job runner + token auth) + `dashboard/env.rc` (`d_dashboard` command).
2. **Phase 2 — Run-Time UI (Container/Image Manager + Tabbed/Tiled noVNC + Native `d_vnc`/`d_ssh`):**
   - Build `dashboard/static/{index.html,app.js,style.css}` with live instance cards, persistent noVNC `<iframe>` tabs + 2×2 tiling, 1-click `d_commit` / `d_vnc` / `d_run`, and image matrix.
3. **Phase 3 — Build-Time DAG & Streaming Job Queue:**
   - Add the visual layer tree, queued `d_build` / `d_build_fresh` / `d_pull` / `d_test` runner with SSE log streaming and apt/dnf/pacman cache hit summaries.
4. **Phase 4 — Automated Tests:**
   - Add `dashboard/env.rc` and `dashboard/bridge.sh` to `tests/shellcheck.sh`, add stubbed-podman unit tests for `bridge.sh` and `server.py` API auth/endpoints in `tests/`.

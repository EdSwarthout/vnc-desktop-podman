# Host Dashboard Plan (Run-Time & Build-Time Control Plane)

> **Design Status:** Locked (`/grill-me` review complete)
> - **Tech Stack:** **`uv`-managed Python backend (`FastAPI` + `WebSockets`)** via PEP 723 inline script metadata (`uv run dashboard/server.py`, using `/opt/uv/bin/uv` or host `uv`) + **vanilla JS/CSS SPA** in `dashboard/static/`, backed by `env.rc` via `dashboard/bridge.sh`.
> - **Run-Time UX:** **Control-plane & launcher only** — **no embedded noVNC `<iframe>`s**. Clicking **[Open noVNC]** opens/focuses a separate native browser tab (`window.open(url, "novnc-" + d_name)`), preserving full browser tab ergonomics and Fullscreen Keyboard Lock. Includes Container/Image/Shared-Home/Network management, 1-click server-spawned native `d_vnc` / `d_rdp` / `d_ssh` launchers, `vnc-pkg` commit badges + `d_commit_watch` auto-commit toggle, nested image pull/push actions, and a WebSocket Build/Pull/Test DAG queue.

---

## 1. Architecture Overview

1. **`env.rc` as the Single Source of Truth (`dashboard/bridge.sh`):**
   - All distro tables, targets, `d_desktop` choices, port blocks, shared homes (`d_home_name` / `d_home_dir`), network modes (`d_net`), and GPU flags come dynamically from sourcing `env.rc` in `dashboard/bridge.sh`.
   - Any self-contained layer (`container/nvidia/env.rc`, `container/grok/env.rc`, `container/desktops/env.rc`, `container/network/env.rc`, `container/openshell/env.rc`) appears automatically in the UI without duplicating bash logic in Python.
2. **`uv`-Managed FastAPI + WebSockets Server (`dashboard/server.py`):**
   - Uses PEP 723 inline script dependencies (`fastapi`, `uvicorn[standard]`, `websockets`):
     ```python
     #!/usr/bin/env -S uv run --script
     # /// script
     # requires-python = ">=3.11"
     # dependencies = ["fastapi>=0.115", "uvicorn[standard]>=0.32"]
     # ///
     ```
   - Launched via `d_dashboard` (defined in `dashboard/env.rc`, sourced at the end of top-level `env.rc`), finding `uv` on `PATH` or `/opt/uv/bin/uv`.
   - Works identically on the host (managing top-level instances) and inside a parent desktop container (managing nested instances!).
3. **Strict Localhost Security & Zero Secret Leakage:**
   - Binds `127.0.0.1:${d_dash_port:-6070}` only.
   - Generates a random 32-byte startup token (`secrets.token_urlsafe(32)`), opens `http://127.0.0.1:6070/#token=...` once to exchange into an `HttpOnly; SameSite=Strict` session cookie + `X-CSRF-Token` header, and validates `Host`/`Origin` on every HTTP & WebSocket endpoint (preventing localhost CSRF and DNS rebinding).
   - **Never** reads, logs, or transmits `.env`, `VNC_PASSWORD`, `passwd.plain`, or `rdp-pass` over HTTP/WebSockets, and never appends `?password=` to noVNC URLs.

---

## 2. Detailed Feature Modules

### 2.1 Run-Time Control Plane

```
+-----------------------------------------------------------------------------------+
| vnc-desktop-podman Dashboard   [Host: workstation] [Auto-Commit: ON] [+ Create]   |
| [ Instances (3 running, 2 stopped) ]   [ Homes (2 shared) ]   [ Images ] [ Build ]|
+-----------------------------------------------------------------------------------+
| 🟢 u26-desktops-6901  (Desktop: kde | Home: home-work | Net: default)             |
|    CPU 6.2% | RAM 1.8 GB | PIDs 412 / 16384 | VNC :6901  noVNC :6081  SSH :7901   |
|    [Open noVNC ↗]  [Launch VNC]  [SSH Terminal]  [Switch DE]  [Stop]  [Logs]      |
+-----------------------------------------------------------------------------------+
| 🟢 nvpt2611-gnome-agy-7601  (GPU: nvidia.com/gpu=all | Net: openshell)            |
|    ⚠️ Commit Requested: vnc-pkg install npm ripgrep (2m ago) -> [Commit Snapshot] |
|    [Open noVNC ↗]  [Launch VNC]  [SSH Terminal]  [Nested Images ⇄]  [Stop]        |
+-----------------------------------------------------------------------------------+
```

1. **Client Launchers (External Browser Tabs + Server-Spawned Native Viewers):**
   - **[Open noVNC ↗]:** Calls `window.open("http://127.0.0.1:<novnc_port>/vnc.html", "novnc-" + d_name)` (or `https://` when accessed remotely over TLS), opening or focusing the dedicated browser tab for that desktop so native Fullscreen Keyboard Lock works cleanly.
   - **[Launch VNC (`d_vnc`)]:** `POST /api/instances/{name}/launch/vnc` spawns a detached host `d_vnc` process (`vncviewer` appears directly on the host display with credentials fed locally via file/env).
   - **[Launch RDP (`d_rdp`)]:** Shown when `gnomewl` (or `desktops` with `gnomewl`) has `d_rdp=1`; spawns host `d_rdp` (`xfreerdp3` with stdin password).
   - **[SSH Terminal (`d_ssh`)]:** Spawns the host's terminal emulator running `d_ssh` (or `d_exec -it bash`), plus a 1-click **[Copy `d_ssh` / Enroll Key (`d_ssh_enroll`)]** button.

2. **Container & Shared-Home Management:**
   - **Create / Run Modal:** Dynamic selectors populated from `bridge.sh`:
     - Distro & Target (plus `d_desktop` selector when `target=desktops`)
     - Slot `N` (`Auto next free (d_run_new)` or `1..49` with live port preview)
     - Home Mode: `Default per-instance`, `Named Shared Home (d_home_name)`, or `Custom / Nested Home Path (d_home_dir)`—showing a live badge if that home is currently locked by another running container!
     - Network Mode (`default`, `isolated`, `priv:<name>`, `enclave:<name>`, `openshell` + policy profile)
     - Options: `d_ssh=1`, `d_gpu=auto|1|0`, `d_dri_render=auto`, `d_rdp=1`.
   - **Live WebSocket Telemetry (`/ws/state`):** Streams container status transitions, `podman stats` (CPU %, RSS, and **PIDs vs. `d_pids_limit=16384`** warning bar), and `$d_home/.config/vnc-desktop/commit-requested` changes.
   - **`vnc-pkg` Commit & Auto-Commit Daemon:**
     - Displays pending `pkg.log` lines when `commit-requested` exists, with 1-click **[Commit (`d_commit`)]** and **[Uncommit (`d_uncommit`)]**.
     - Per-instance or global **Auto-Commit** toggle (runs an async file-watcher inside `server.py` equivalent to `d_commit_watch`!).
   - **Safe Delete (`d_rm`):** Explicit confirmation dialog that clearly states whether the home is per-instance (will be deleted) or a shared/custom home (preserved by default unless `--rm-home` is explicitly checked).

3. **Image & Nested-Podman Manager:**
   - **`Distro × Target` Matrix:** Shows locally built images (size, build timestamp), GHCR-pullable targets (`d_pull`), committed per-instance snapshots (`<tag>-<port>` with **Stale Snapshot** warning when the base `<tag>` was rebuilt more recently!), and 1-click `podman image prune`.
   - **Nested Image Pull / Push Drawer:** Select any running (or stopped) instance to list nested images inside its storage and run `d_img_pull_from` (Nested → Host) or `d_img_push_to` (Host → Nested) with progress feedback.

### 2.2 Build-Time Module (Visual Layer DAG & WebSocket Build Queue)

1. **Interactive Layer Dependency Tree:**
   - Renders the selected distro's build graph:
     `upstream base` → `base` → `vnc` → `browser` → `{xfce, lxqt, gnome, ..., desktops}` → `<desktop>-<agent>`
   - Highlights cached vs. missing layers and lets the user queue builds:
     - **Build (`d_build`)**
     - **Fresh Build (`d_build_fresh`: `--pull=newer --no-cache`)**
     - **Pull Prebuilt (`d_pull` from GHCR)**
     - **Overlay `user_files` (`d_build_user_files`)**
     - **Smoke Test (`d_test N <target>`)**
2. **WebSocket Job Queue & Streaming ANSI Console (`/ws/jobs/{job_id}`):**
   - Runs build/pull/test jobs sequentially in a managed background queue so concurrent `podman build` steps on shared parent stages never race.
   - Streams live build logs over WebSockets, retains job logs across page reloads, and parses `d_build`'s completion summary (`built in XmYs`, `apt/dnf/pacman downloaded/needed`) alongside shared `apt-cache-<distro>` disk usage.

---

## 3. Directory Layout & Phased Implementation

```text
dashboard/
  env.rc          # d_dashboard [--port PORT] [--no-browser], sourced by top-level env.rc
  bridge.sh       # Read-only JSON inventory & validated argv action wrapper around env.rc
  server.py       # PEP 723 `uv run` FastAPI + WebSockets server (localhost + CSRF auth)
  README.md       # Usage, SSH tunnel recipe, security model
  static/
    index.html    # Single-page control plane
    app.js        # Vanilla ES module frontend (WebSocket state/logs, modals, window.open)
    style.css     # Clean dark/light responsive layout
```

1. **Phase 1 — `bridge.sh`, `dashboard/env.rc`, & FastAPI Core (`server.py`):**
   - Implement token/cookie CSRF handshake, `bridge.sh` JSON inventory, `/ws/state` live poller, and strict argv validation for lifecycle actions.
2. **Phase 2 — Run-Time UI (Instances, Shared Homes, Images, Native & Tab Launchers):**
   - Build the Instances cards, Create modal, `window.open` named-tab noVNC launcher, server-side `d_vnc`/`d_rdp`/`d_ssh` spawners, `commit-requested` workflow + auto-commit watcher, and Image matrix.
3. **Phase 3 — Build-Time DAG & WebSocket Job Queue:**
   - Add the interactive layer graph, queued `d_build` / `d_build_fresh` / `d_pull` / `d_test` runner, streaming log viewer, and cache telemetry.
4. **Phase 4 — Tests & CI:**
   - Add `dashboard/env.rc` and `dashboard/bridge.sh` to `tests/shellcheck.sh`; add stubbed-podman unit tests for `bridge.sh` and FastAPI `TestClient` auth/API tests.

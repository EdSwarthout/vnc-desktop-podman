# `vnc-desktop-podman` Project Plans & Locked Design Roadmap

> **Status:** All 5 plans reviewed and locked via `/grill-me`. Wave 1 (1A, 1B, 1C), Wave 2B (`$HOME` GUI installers — finishes Plan 04 and Plan 02's GUI installers), and Wave 3A (unified `desktops` target, scoped to Ubuntu & NGC `lxqt` + `gnome` X11 subset; Wayland postponed) are implemented. Wave 2A (Plan 05) is postponed.

This directory contains the architecture roadmap and locked engineering plans expanding on [TODO.md](TODO.md) and top-level [../../TODO.md](../../TODO.md). Every plan preserves the project's core invariants: rootless Podman (`keep-id`), no general `sudo`, zero secret leakage (`VNC_PASSWORD` and API keys never in container env or cmdlines), architecture neutrality (`amd64` + `arm64`), and the `self-contained-layer` pattern (`container/<name>/env.rc`).

Reviews: [claude-review.md](claude-review.md) (Wave 1A/1B implementation, `v1..agy_plan`, and the locked plan decisions).

---

## Locked Design Summary Across All 5 Plans

| # | Plan Document | Locked Architecture & Key Decisions |
|---|---|---|
| **01** | [01-keyboard-hotkeys.md](01-keyboard-hotkeys.md) | **Transport & Client Fixes Only (Stock DE Shortcuts Preserved):**<br>• Leave all 11 desktop environments' stock shortcuts untouched.<br>• `d_vnc`: `d_vnc_opts=()` + automatic nested `-MenuKey=F9` (outer keeps `F8`; TigerVNC `FullscreenSystemKeys=1` is default).<br>• `d_novnc`: Fullscreen Keyboard Lock (`container/novnc-kbd-lock.js` → `app/kbd-lock.js`, Chromium over secure contexts) + optional `d_novnc_params` (rejecting `password=`).<br>• `gnomewl` & `d_rdp`: `xfreerdp3` `+grab-keyboard -toggle-fullscreen -decorations` and `VNC_KBD_LAYOUT` / `d_rdp_opts` forwarding. |
| **02** | [02-shared-homes-and-unified-images.md](02-shared-homes-and-unified-images.md) | **Strictly Sequential Shared Homes + Unified `desktops` Image + `$HOME` GUI Agent Installers:**<br>• **Shared Homes:** Strictly sequential full-home sharing (`d_run` refuses to start a second running container on the same home; Chrome/Electron profiles are never split). Selected via `d_home_name=<name>` (`$d_dir/home-<name>`) or `d_home_dir=<path>` (explicit path). Protected in `d_rm` (`--rm-home`). Fixes `start.sh` `passwd.plain`/`rdp-pass` refresh on existing homes, moves `XAUTHORITY` to `/tmp/.Xauthority`, and separates nested Podman storage only across Podman 4 (`storage-cni`) vs. Podman 5 (`storage`).<br>• **Single Desktop Image (`d_target=desktops` per distro):** Co-installs all X11 + non-GPU Wayland desktops of a distro, chosen via `d_desktop=<de>` (`VNC_DESKTOP`) or persisted in `~/.config/vnc-desktop/desktop` via an in-desktop **Switch Desktop** launcher.<br>• **GUI Agent Apps:** Keep unified images lean via runtime `$HOME` installers (`install_{antigravity,opencode,claude,codex,cursor,podman}_desktop` in `container/cli-installers/`) into `~/.local/`, persisting across rebuilds and shared homes. |
| **03** | [03-host-dashboard.md](03-host-dashboard.md) | **`uv`-Managed FastAPI + WebSockets Control Plane & Launcher (`dashboard/`):**<br>• **Stack:** PEP 723 `uv run dashboard/server.py` (`FastAPI` + `WebSockets`) + vanilla JS/CSS SPA on `127.0.0.1:6070` with startup token/CSRF protection and `dashboard/bridge.sh` sourcing `env.rc`.<br>• **Run-Time UX:** Control-plane & launcher only (**no embedded noVNC `<iframe>`s**—opens/focuses native browser tabs via `window.open(..., "novnc-" + d_name)` so native tabs and Fullscreen Keyboard Lock work cleanly), 1-click host `d_vnc` / `d_rdp` / `d_ssh` launchers, live CPU/RAM/`PIDs / 16384` telemetry, `vnc-pkg` `commit-requested` workflow + auto-commit watcher, shared-home & `d_net` selectors, and nested image pull/push drawer.<br>• **Build-Time UX:** Visual layer DAG + WebSocket-streamed build/pull/test queue with `apt`/`dnf`/`pacman` cache hit metrics. |
| **04** | [04-podman-nested-and-desktop.md](04-podman-nested-and-desktop.md) | **Minimal Composable Nested Mix-and-Match & Podman Desktop:**<br>• **Images:** `d_img_pull_from` & `d_img_push_to` via `podman save --format oci-archive \| podman load` (works on running instances via `d_exec` and stopped homes via `d_run_cmd`; no SSH prerequisite).<br>• **Homes:** Directly mount nested homes (`$parent_home/Containers/<nested_name>`) on the host via `d_home_dir=<path>` with cross-level sequential active-container locking (no separate `d_promote_nested` needed).<br>• **Podman Desktop:** `/usr/local/bin/vnc-podman-sock` in `base` + `install_podman_desktop` in `container/cli-installers/` (0 MB image bloat) + `d_podman_remote` (`podman system connection add` over `d_ssh=1`) for Host Podman Desktop. |
| **05** | [05-networking-private-and-openshell.md](05-networking-private-and-openshell.md) | **Private Networks & Host-Level NVIDIA OpenShell:**<br>• **Private Networks (`container/network/env.rc`):** `d_net=isolated` (air-gapped `127.0.0.1` VNC, 0 egress), `d_net=priv:<name>` (air-gapped `--internal` multi-container DNS enclave), `d_net=enclave:<name>` (NATed multi-container DNS network), and `d_host_ports=(...)` selective host loopback access.<br>• **NVIDIA OpenShell (`container/openshell/`):** **Host-level `d_net=openshell` only**—pairs `d_net=isolated` (`127.0.0.1` VNC inbound, 0 raw egress) with a host `openshell-supervisor` YAML L7 egress proxy + zero-exposure API key credential broker, covering full GPU NGC desktops and GUI Electron agents alike. |
| **06** | [06-helium-browser.md](06-helium-browser.md) | **Helium Browser `$HOME` Installer *(Done)*:**<br>• `install_browser_helium` in `container/cli-installers/`: official tarball → `~/.local/opt/helium` (SHA-256 from the GitHub release digest + GPG when `gpg` exists), `--no-sandbox --password-store=basic` launcher and desktop entry.<br>• **Widevine is left to Helium's own opt-in prompt.** Pre-enabling it (seeding Chrome's CDM and setting `helium.widevine_consent`) was considered and dropped; see the plan. |
| **07** | [07-cli-installers-layer.md](07-cli-installers-layer.md) | **CLI Installers as an End-of-Build Overlay *(Done)*:**<br>• `install_*` leave the distro `browser` stages; `container/cli-installers/{Containerfile,env.rc}` overlays them onto the image `d_build`/`d_pull` produces (top-level only, before user-files; `d_cli_installers=0` off; `d_build_cli_installers`), so an installer edit rebuilds one tiny layer. Release workflows apply the same step.<br>• Invariant: installers run from anywhere (no self-path lookups or sibling calls; checked in `tests/shellcheck.sh`). |

---

## Architecture Dependency Graph

```mermaid
flowchart TD
    Home["Wave 1A: Sequential Shared Homes\n(d_home_name, d_home_dir, /tmp/.Xauthority,\npasswd.plain refresh, CNI/Netavark split)"]
    Nested["Wave 1B: Nested Image Pull/Push & Socket\n(vnc-podman-sock, d_img_pull_from,\nd_img_push_to, d_podman_remote)"]
    Keys["Wave 1C: Transport Hotkey Fixes\n(d_vnc nested F9 MenuKey, noVNC lock,\ngnomewl xfreerdp3 chord grab)"]

    Net["Wave 2A: Private & OpenShell Networks\n(d_net=isolated|priv|enclave, d_host_ports,\nhost-level d_net=openshell + YAML policies)"]
    GUIInst["Wave 2B: $HOME GUI App Installers\n(install_podman_desktop +\ninstall_*_desktop in cli-installers/)"]

    MultiDE["Wave 3A: Unified 'desktops' Target\n(container/desktops/, d_desktop=<de>,\nvnc-switch-desktop live session switch)"]
    Dash["Wave 3B: Host Dashboard (dashboard/)\n(uv FastAPI + WebSockets + vanilla JS,\nnative browser tab launcher + Build DAG)"]

    Home -->|"d_home_dir mounts nested homes"| Nested
    Home -->|"persists ~/.local/opt apps"| GUIInst
    Nested -->|"vnc-podman-sock"| GUIInst
    Net -->|"d_net=isolated L3/L4 perimeter"| Net
    Home --> MultiDE
    Home --> Dash
    Nested --> Dash
    Net --> Dash
    MultiDE --> Dash
```

---

## Implementation Order

1. **Wave 1 — Core Runtime Foundations *(Done)*:**
   - **1A — Shared Homes ([Plan 02](02-shared-homes-and-unified-images.md) Part A) *(Done)*:** `d_home_name`, `d_home_dir`, sequential active-container lock (top-level + nested cross-check), `d_rm` protection, `/tmp/.Xauthority`, `start.sh` `passwd.plain`/`rdp-pass` refresh, and Podman 4 `storage-cni` separation.
   - **1B — Nested Image Pull/Push & Podman Socket ([Plan 04](04-podman-nested-and-desktop.md)) *(Done)*:** `/usr/local/bin/vnc-podman-sock` in `base` (auto-started with `d_ssh=1`, `d_podman_sock=0` opt-out), `d_img_pull_from`, `d_img_push_to`, `d_img_list_in`, and `d_podman_remote`.
   - **1C — Transport Hotkey Fixes ([Plan 01](01-keyboard-hotkeys.md)) *(Done)*:** `d_vnc_opts` + nested `-MenuKey=F9`, `container/novnc-kbd-lock.js` (`app/kbd-lock.js`) + `d_novnc_params`, `gnomewl` `xfreerdp3` `+grab-keyboard -toggle-fullscreen -decorations` / layout forwarding, and `tests/hotkeys.sh`.
2. **Wave 2 — `$HOME` GUI Installers *(2B Done)* & Networking Isolation *(2A Postponed)*:**
   - **2B — `$HOME` GUI App Installers ([Plan 02](02-shared-homes-and-unified-images.md) & [Plan 04](04-podman-nested-and-desktop.md)) *(Done)*:** `install_podman_desktop` and `install_{antigravity,opencode,claude,codex,cursor}_desktop` in `container/cli-installers/` (install into `~/.local/`, persist across rebuilds and shared homes; `install_antigravity_desktop` installs the Python SDK by default with `--no-sdk` to skip).
   - **Pods *(Done)*:** `container/pod/env.rc` (`d_pod=NAME d_run`, `d_pod_create`, `d_pod_ls`, `d_pod_rm`) via `d_run`'s `_d_run_net` hook, which 2A's `d_net` will share.
   - **2A — Private & OpenShell Networking ([Plan 05](05-networking-private-and-openshell.md)) *(Postponed)*:** `container/network/env.rc` (`isolated`, `priv:<name>`, `enclave:<name>`, `d_host_ports`) and host-level `container/openshell/` (`d_net=openshell` + starter YAML policies).
3. **Wave 3 — Unified `desktops` Image *(3A Done — X11 `lxqt` + `gnome` subset)* & Host Dashboard:**
   - **3A — Unified `desktops` Target ([Plan 02](02-shared-homes-and-unified-images.md) Part B) *(Done — Ubuntu & NGC `lxqt` + `gnome` X11 subset; Wayland postponed)*:** `container/desktops/`, `d_desktop=<de>`, and `vnc-switch-desktop`.
   - **3B — Host Dashboard ([Plan 03](03-host-dashboard.md)):** `dashboard/` (`uv` FastAPI + WebSockets + vanilla JS SPA) exposing all implemented features in one control plane.

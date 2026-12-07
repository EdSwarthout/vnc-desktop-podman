# `vnc-desktop-podman` Project Plans & Roadmap Index

This directory contains researched engineering plans for the next set of major features in `vnc-desktop-podman` (expanding on [TODO.md](TODO.md) and top-level [../../TODO.md](../../TODO.md)). Every plan is designed around the project's core invariants: rootless Podman (`keep-id`), no general `sudo`, zero secret leakage (`VNC_PASSWORD`/API keys never in container env or cmdlines), architecture neutrality (`amd64` + `arm64`), and the `self-contained-layer` pattern (`container/<name>/env.rc`).

---

## Plan Index

| # | Plan Document | Scope & Key Highlights |
|---|---|---|
| **01** | [01-keyboard-hotkeys.md](01-keyboard-hotkeys.md) | **Keyboard & Desktop Hotkeys:** TigerVNC `PassSystemKeys` + nested `F8`/`F9` `MenuKey` split; noVNC Fullscreen Keyboard Lock (`navigator.keyboard.lock()`); `gnomewl` `xfreerdp3` chord/layout forwarding (`Super+Space`); universal `Ctrl+Alt+T` / `Ctrl+Alt+Space` browser-safe baseline across all 11 desktops; `tests/hotkeys.sh`. |
| **02** | [02-shared-homes-and-unified-images.md](02-shared-homes-and-unified-images.md) | **Shared Homes & Single ("All-in-One") Images:**<br>• *Single Home (`d_home_name=<name>`):* Fixes 5 concrete audit findings (`start.sh` skipping `passwd.plain`/`rdp-pass` after an X11 first boot, `~/.Xauthority` → `/tmp/.Xauthority`, CNI-vs-Netavark nested Podman `graphroot` isolation, Chrome/Electron `SingletonLock` sequential vs concurrent modes, `d_rm` guard).<br>• *Single Image:* `gnome-agents` / `lxqt-agents` (all 5 GUI agents + unified `/opt/venv`) and `omni` (all desktops + dynamic `VNC_DESKTOP` session/Wayland dispatch in `start.sh`). |
| **03** | [03-host-dashboard.md](03-host-dashboard.md) | **Host Dashboard (`dashboard/`):** Local `127.0.0.1` web control plane (zero heavy deps, backed directly by `env.rc` + CSRF token auth):<br>• *Run Time:* Persistent multi-tabbed & 2×2 tiled **noVNC workspace**, 1-click native `d_vnc`/`d_rdp`/`d_ssh` launchers, live CPU/RAM/`pids.max` telemetry, `vnc-pkg` `commit-requested` badges & 1-click `d_commit`, `distro × target` image matrix (`d_pull`/stale commit warnings).<br>• *Build Time:* Visual layer DAG, build queue, live SSE log console, shared `apt`/`dnf`/`pacman` cache hit metrics. |
| **04** | [04-podman-nested-and-desktop.md](04-podman-nested-and-desktop.md) | **Podman Mix-and-Match (Nested ↔ Host) & Podman Desktop:**<br>• *Images:* `d_img_pull_from` / `d_img_push_to` (`podman save \| podman load` over `d_exec`, or layer-deduplicated `podman image scp` over `d_ssh`).<br>• *Homes & Promotion:* `d_promote_nested` (promotes a nested container's home + committed image to a top-level host slot, leveraging `keep-id` × `keep-id` UID equivalence and `start.sh`'s `podman system migrate`).<br>• *Podman Desktop:* Auto-starting systemd-less `podman system service` (`/usr/local/bin/vnc-podman-sock`), `install_podman_desktop` / layer wrapper, and host Podman Desktop SSH remote attachment to nested engines. |
| **05** | [05-networking-private-and-openshell.md](05-networking-private-and-openshell.md) | **Private Networks & NVIDIA OpenShell Integration:**<br>• *Private Network (`d_net`):* `isolated` (air-gapped VNC: `127.0.0.1` inbound VNC/noVNC/SSH, 0 internet/LAN egress), `priv:<name>` (`podman network create --internal` multi-container enclave with `aardvark-dns`), and `d_host_ports` (`pasta` loopback fix).<br>• *NVIDIA OpenShell:* Both **In-Container OpenShell** (sandboxing CLI coding agents via `vnc-podman-sock` on Podman 5 distros) and **Host-Level `d_net=openshell`** (governing an entire GPU/GUI VNC Agent Desktop with YAML L7 egress policies + zero-exposure API key brokering!). |

---

## Cross-Workstream Architecture Map & Synergies

Several foundational building blocks unlock multiple workstreams at once:

```mermaid
flowchart TD
    Sock["vnc-podman-sock\n(Systemd-less rootless podman.sock)"]
    HomeFixes["Shared Home Fixes\n(/tmp/.Xauthority, passwd.plain refresh,\nper-instance podman graphroot)"]
    IsoNet["Private / Internal Network\n(d_net=isolated / priv:<name>)"]

    Sock --> PD["04: Podman Desktop\n(In-container & Host SSH remote)"]
    Sock --> ImgScp["04: Incremental Image Pull/Push\n(podman image scp)"]
    Sock --> InOS["05: In-Container NVIDIA OpenShell\n(Podman compute driver)"]

    HomeFixes --> SharedHome["02: Single Host Home\n(d_home_name across DEs/Distros/Agents)"]
    HomeFixes --> NestedMix["04: Nested <-> Host Home Promotion\n(d_promote_nested --mode=bind/move)"]

    IsoNet --> PrivEnclave["05: Air-Gapped VNC & Multi-Container Enclaves"]
    IsoNet --> OuterOS["05: Host-Level OpenShell VNC Desktop\n(127.0.0.1 VNC inbound + YAML proxy egress)"]

    SharedHome --> Dash["03: Host Dashboard\n(Unified Runtime + Build-Time UI)"]
    NestedMix --> Dash
    PrivEnclave --> Dash
```

---

## Recommended Implementation Order

1. **Wave 1 — Core Runtime Enablers (Fast, High Leverage, Unblocks Everything Else):**
   - **Shared Home & Nested Home Foundations ([Plan 02](02-shared-homes-and-unified-images.md) Phase 1 + [Plan 04](04-podman-nested-and-desktop.md) Phases 1–2):**
     - `/tmp/.Xauthority` in `vncserver-wrapper`, `start.sh` Wayland/RDP password refresh on existing homes, `d_home_name=<name>`, `vnc-podman-sock`, `d_img_pull_from` / `d_img_push_to`, and `d_promote_nested`.
   - **Keyboard & Hotkeys Baseline ([Plan 01](01-keyboard-hotkeys.md)):**
     - Nested `MenuKey=F9` in `d_vnc`, universal `Ctrl+Alt+T` / launcher chords across desktops, `gnomewl` chord test, and `tests/hotkeys.sh`.
2. **Wave 2 — Networking Isolation & Podman Desktop ([Plan 05](05-networking-private-and-openshell.md) Phase 1–2 + [Plan 04](04-podman-nested-and-desktop.md) Phase 3):**
   - `container/network/env.rc` (`d_net=isolated`, `d_net=priv:<name>`, `d_host_ports` pasta verification).
   - `install_podman_desktop` CLI installer (and/or optional layer) + host `d_podman_connection` helper.
   - NVIDIA OpenShell spike & `container/openshell/` policy profiles.
3. **Wave 3 — Unified Images & Host Dashboard ([Plan 02](02-shared-homes-and-unified-images.md) Phases 2–3 + [Plan 03](03-host-dashboard.md)):**
   - `container/agents/` (`gnome-agents`, `lxqt-agents`) and `container/omni/` (`VNC_DESKTOP` runtime switcher).
   - `dashboard/` (`d_dashboard`) exposing all Wave 1 & Wave 2 capabilities (shared homes, network modes, nested image promotion, tabbed/tiled noVNC, and build DAG) in one visual UI!

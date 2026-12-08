# Networking Plan: Private Networks & NVIDIA OpenShell Integration

> **Design Status:** Locked (`/grill-me` review complete)
> - **Private Networks (`container/network/env.rc`):** Support all three topologies—**`d_net=isolated`** (air-gapped single container: `127.0.0.1` VNC/noVNC/SSH inbound, 0 egress), **`d_net=priv:<name>`** (air-gapped multi-container `--internal` DNS enclave, 0 egress), and **`d_net=enclave:<name>`** (NATed multi-container DNS network)—plus **`d_host_ports=(...)`** for selective host loopback service forwarding via `pasta`.
> - **NVIDIA OpenShell (`container/openshell/`):** **Host-level `d_net=openshell` only** (no in-container nested `openshell` install). Governs the **entire VNC desktop container** from the host by pairing the isolated `127.0.0.1`-inbound VNC network with a host `openshell-supervisor` YAML L7 egress proxy and zero-exposure API key credential broker—working cleanly with NVIDIA NGC GPUs (`d_gpu=1`) and GUI Electron agents without nested `cgroups` or Podman 4.9 limits.

---

## 1. Part A: Private Networks (`container/network/env.rc`)

### 1.1 Supported `d_net` Modes & `d_host_ports`

Why `--network=none` cannot be used directly: `--network=none` disables Podman port publishing (`-p`), breaking `d_vnc`, `d_novnc`, and `d_ssh`. Instead, `container/network/env.rc` wraps `_d_run_args` / `d_run` to provide four clean networking modes:

| Setting | Inbound (Host → VNC/noVNC/SSH/RDP) | Outbound (Container → Internet/LAN) | Container ↔ Container DNS | Mechanism |
|---|---|---|---|---|
| **`d_net=""` (default)** | `d_bind` (LAN or `127.0.0.1`) | Unrestricted (`pasta`) | Via host ports | Standard rootless `pasta` |
| **`d_net=isolated`** | Forced `127.0.0.1` **only** | **Blocked (0 WAN/LAN egress)** | Blocked | Single-container air-gap (`--network=pasta:--no-net` or dedicated per-instance `--internal` netavark bridge; verified with negative egress checks) |
| **`d_net=priv:<name>`** *(or `priv`)* | Forced `127.0.0.1` (unless `d_bind` explicitly set) | **Blocked (`--internal`, 0 WAN egress)** | **Allowed + `aardvark-dns`** (`<d_name>`) | `podman network create --internal vnc-priv-<name>` |
| **`d_net=enclave:<name>`** | `d_bind` (or `127.0.0.1`) | Allowed (NAT) | **Allowed + `aardvark-dns`** (`<d_name>`) | `podman network create vnc-enclave-<name>` |

#### Selective Host Loopback Forwarding (`d_host_ports=(...)`)
- Resolves [../../TODO.md](../../TODO.md#L63-L75) (`pasta:-T,<port>,--map-gw` investigation):
  - Allows exposing specific host-local services (such as a host Ollama server on `11434`, vLLM on `8000`, or local Git/proxy port) into an instance (`d_host_ports=(11434 8000)`) via `pasta` `-T` loopback forwarding without opening broad LAN routing.
  - Spike verification on Podman 5 (`ubuntu` 26.04, top-level & nested): test IPv4 `127.0.0.1` vs IPv6 `::1` listener binding on the parent and document `-T` vs `--map-gw` + `host.containers.internal`.

#### Podman 4.9 Detection Guard
- User-defined rootless Podman bridge networks (`priv:<name>`, `enclave:<name>`) require Podman 5 (`netavark` + `pasta`).
- **Host-side:** Any Podman 5 host can run **any** container image on `d_net=priv:<name>` or `d_net=isolated`—including Ubuntu 24.04 NVIDIA NGC images (`nvpt`, `nvjax`, `nvcdl`)!
- **Nested-side (inside an NGC 24.04 instance with Podman 4.9):** `container/network/env.rc` checks `podman --version` (and `podman info -f '{{.Host.NetworkBackend}}'`); if `< 5.0` / `cni`, bridge modes fail fast with an actionable message pointing to top-level Podman 5.

---

## 2. Part B: Host-Level NVIDIA OpenShell Network (`d_net=openshell`)

### 2.1 Architecture: Whole-Container Governed Egress + Zero-Exposure Credentials

By enforcing [NVIDIA OpenShell](https://github.com/NVIDIA/OpenShell) at the **host Podman level** around the VNC desktop container (`d_net=openshell`), we get four major advantages:
1. **Works with Full NVIDIA GPU CDI (`d_gpu=1`):** Top-level `nvpt`, `nvjax`, and `nvcdl` containers keep full `--device nvidia.com/gpu=all` hardware access while having every outbound network connection governed by OpenShell!
2. **Covers GUI Electron Agents & Browsers Too:** Google Antigravity, Claude Desktop, OpenCode Desktop, ChatGPT/Codex, Cursor, Chrome, and terminal CLIs inside the desktop are **all** subject to the exact same network perimeter—no agent can bypass OpenShell by spawning an unwrapped subprocess.
3. **Avoids Nested Container Limits:** Runs on the host's Podman 5 + cgroups v2 + `systemd --user` socket, completely avoiding nested `cgroups = "disabled"` and NGC's in-container Podman 4.9.
4. **Zero-Exposure API Keys:** Raw secrets (`NVIDIA_API_KEY`, `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GITHUB_TOKEN`, `XAI_API_KEY`) stay inside the host-side `openshell-supervisor` / credential store—never written to `$d_home`, container env vars, or `/proc/*/environ` inside the VNC desktop!

```mermaid
flowchart LR
    User["Host User\n(d_vnc / d_novnc / d_ssh on 127.0.0.1)"]
    subgraph HostPodman["Host Rootless Podman (d_net=openshell)"]
        Desktop["vnc-desktop Container\n(Air-gapped L3/L4: 0 direct WAN/LAN egress)\nGPU CDI + Desktop + GUI/CLI Agents"]
        Sup["openshell-supervisor Companion\nYAML Policy Engine + L7 HTTPS Proxy\n+ Dynamic API Key Broker + OCSF Logs"]
        Chan["Shared Control/Proxy Socket Volume\n(/.openshell/...)"]
        Desktop <-->|"All outbound HTTPS/REST via socket/proxy"| Chan <--> Sup
    end
    Cloud["Approved Endpoints Only\n(integrate.api.nvidia.com, api.anthropic.com,\napi.openai.com, api.github.com, pypi.org)"]
    User -->|"127.0.0.1:<port> -> :5901 / :6080 / :2222"| Desktop
    Sup -->|"Injects Authorization headers on egress"| Cloud
```

### 2.2 How Inbound VNC/noVNC/SSH Coexists with OpenShell Zero-Egress

1. **L3/L4 Perimeter (`d_net=isolated` internal network):**
   - The VNC desktop container runs on an air-gapped internal network (`d_bind=127.0.0.1`, zero default route, zero external DNS/NAT).
   - Host `127.0.0.1:<vnc_port>`, `127.0.0.1:<novnc_port>`, and `127.0.0.1:<ssh_port>` still forward cleanly into `:5901`, `:6080`, and `:2222`, so `d_vnc`, `d_novnc`, `d_ssh`, and the Host Dashboard work with **zero changes**!
   - Any process inside the desktop attempting a direct raw socket connection (`curl https://evil.example`, reverse shell, DNS exfiltration) hits `ENETUNREACH` at the kernel level.
2. **L7 Supervised Egress (`openshell-supervisor` companion):**
   - `container/openshell/env.rc` manages a paired companion supervisor (`$d_name-openshell`) connected via a shared Unix socket volume (or dedicated internal proxy bridge) and configures proxy/CA trust inside the container (`HTTPS_PROXY`, `HTTP_PROXY`, and OpenShell's local inspection CA when credential injection is active).
   - `openshell-supervisor` evaluates every outbound request against the instance's YAML policy (`d_openshell_policy`), injects bearer credentials for matching provider endpoints, and writes structured OCSF allow/deny audit logs viewable from the host (`d_openshell_logs`).
   - Stopping or removing the instance (`d_rm`) automatically tears down its paired `$d_name-openshell` supervisor container and ephemeral socket volume.

### 2.3 Composable Starter YAML Policies (`container/openshell/policies/`)

Ship ready-to-use, auditable policy presets selectable via `d_openshell_policy=<preset_or_path>` (default `agent-dev`):

1. **`strict-airgap.yaml`:** Zero outbound endpoints (pure audit logging of attempted connections).
2. **`agent-dev.yaml` (Default):**
   - **LLM / Agent Providers (with brokered credentials from host env / secret store):**
     - NVIDIA NIM (`integrate.api.nvidia.com:443` ← `NVIDIA_API_KEY`)
     - Anthropic (`api.anthropic.com:443` ← `ANTHROPIC_API_KEY`)
     - OpenAI (`api.openai.com:443` ← `OPENAI_API_KEY`)
     - Google Gemini / Antigravity (`generativelanguage.googleapis.com:443` ← `GEMINI_API_KEY`)
     - xAI (`api.x.ai:443` ← `XAI_API_KEY`)
   - **Read-Only Package & Repo Registries:**
     - `github.com:443`, `api.github.com:443` (`read-only` by default; optional `github-rw.yaml` overlay with brokered `GITHUB_TOKEN`)
     - `pypi.org:443`, `files.pythonhosted.org:443` (`uv` / `pip`)
     - `registry.npmjs.org:443` (`npm` / `npx`)
     - Distro package mirrors (`ubuntu.com`, `debian.org`, `fedoraproject.org`, `archlinux.org`) for `vnc-pkg`

---

## 3. Implementation & Verification Plan

1. **Phase 1 — `container/network/env.rc` (`d_net` & `d_host_ports`):**
   - Implement `d_net=isolated`, `d_net=priv:<name>`, `d_net=enclave:<name>`, and `d_host_ports=(...)` + `d_net_ls` / `d_net_rm` cleanup helpers.
   - Verify with automated tests:
     - `d_net=isolated`: `noVNC` answers on `127.0.0.1:<port>`, while `d_exec curl` / `ping` to external IP and host LAN IP fail immediately (`ENETUNREACH`).
     - `d_net=priv:test`: two containers on `priv:test` resolve and reach each other by container name over HTTP while both have 0 external internet egress.
     - `d_host_ports=(PORT)`: container reaches a test listener on host `127.0.0.1:PORT`.
2. **Phase 2 — Host-Level OpenShell Spike & `container/openshell/`:**
   - Validate `NVIDIA/OpenShell` supervisor container + socket/proxy wiring against a `d_net=isolated` VNC desktop on `amd64` and `arm64`.
   - Verify three invariants inside the running VNC container:
     1. Allowed endpoint (e.g. `api.github.com` or `integrate.api.nvidia.com`) succeeds and receives brokered auth header without the raw API key existing anywhere in container `env` or `$HOME`.
     2. Unlisted endpoint (`example.com`) is denied and logged in `d_openshell_logs` (`[OCSF] NET:OPEN DENIED`).
     3. Direct bypass ignoring proxy env vars (`curl --noproxy '*' https://1.1.1.1`) fails at L3/L4 (`ENETUNREACH`).
3. **Phase 3 — Docs & NGC Guide Integration:**
   - Document `d_net` in `docs/README.md` and add a dedicated "Running Governed GPU Agent Desktops with NVIDIA OpenShell" section in `docs/NVIDIA-NGC-Getting-Started.md`.

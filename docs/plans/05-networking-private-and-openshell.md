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

---

## 4. Review Notes & Open Concerns (2026-12-09 — Postponed)

> **Status:** **Postponed.** Additional network topologies and use cases (such as `podman pod`s, shared pod network namespaces for sidecars/proxies/local services, and other multi-container patterns) need to be considered alongside this plan before implementation. See also [claude-review.md](claude-review.md#L197-L210).

### 4.1 Part A Concerns (`container/network/env.rc`)

1. **`--network=pasta:--no-net` does not exist and `pasta` does not block egress:**
   - `pasta` has no `--no-net` flag, and `pasta:--no-map-gw` still allows outbound internet traffic (verified in [claude-review.md](claude-review.md#L135-L136)).
   - `d_net=isolated` must commit exclusively to a **per-instance** `--internal` Netavark network (e.g., `vnc-iso-<d_name>`), not a shared `vnc-isolated` network (which would let two isolated containers talk to each other).
2. **Per-instance network lifecycle & subnet pool exhaustion:**
   - Each `--internal` Netavark network consumes a `/24` from Podman's default `10.89.0.0/16` subnet pool (~256 networks).
   - `d_rm` / `_d_rm` ([../../env.rc](../../env.rc#L1110-L1187)) must detect and remove `vnc-iso-<d_name>` (e.g., by inspecting the container's networks before removal) even when the caller runs `d_rm` without `d_net=isolated` set in their shell.
   - `d_run --replace` ([../../env.rc](../../env.rc#L828)) must reuse an existing per-instance network idempotently rather than failing with `network already exists`.
3. **`d_host_ports=(...)` cannot be combined with bridge `d_net` modes:**
   - `pasta -T` only applies to `--network=pasta:...`, which Podman cannot combine with a Netavark bridge (`isolated`, `priv:*`, `enclave:*`). Define explicit conflict handling (fail fast when both are set, or when `d_run_opts` already contains `--network=`).
   - [../../TODO.md](../../TODO.md#L63-L75) still has an unresolved failure where `--network=pasta:-T,5201,--map-gw` could not reach a parent's port `5201`; that spike must resolve IPv4 `127.0.0.1` vs IPv6 `::1` and `-T` vs `--map-gw` + `host.containers.internal` first.
4. **DGX Spark / Podman 4.9 host mismatch:**
   - [../../container/nvidia/env.rc](../../container/nvidia/env.rc#L92-L93) and [../../TODO.md](../../TODO.md#L41) note that the DGX Spark host itself runs Ubuntu 24.04 with Podman 4.9, so Netavark bridge modes (`isolated`, `priv:*`, `enclave:*`) and `d_net=openshell` will fail on DGX Spark until the host upgrades to Podman 5.
5. **`env.rc` wrapper ordering & command edge cases:**
   - **Wrapper order:** [../../container/sshd/env.rc](../../container/sshd/env.rc#L37-L47) computes `-p "${bind}${port}:2222"` inside its `d_run` wrapper. `container/network/env.rc` must be sourced *after* `container/sshd/env.rc` and wrap `d_run` with a `local d_bind=127.0.0.1` so dynamic scope restricts VNC, noVNC, RDP, and SSH without mutating global `d_bind`.
   - **`d_run_cmd` egress leak:** `d_run_cmd` ([../../env.rc](../../env.rc#L842-L857)) calls `_d_run_args`, not `d_run`. Putting `--network` in `_d_run_args` avoids `d_net=isolated d_run_cmd` silently running with full internet access.
   - **`priv:<name>` details:** Because `d_bind=""` means all interfaces in [../../env.rc](../../env.rc#L113), clarify how to explicitly opt into LAN binding on `priv:<name>` (e.g., `d_bind=0.0.0.0`), define the network name for bare `d_net=priv` (e.g., `vnc-priv-default`), and validate `<name>` with a strict regex.
   - **IPv6 & helpers:** Forced `d_bind=127.0.0.1` does not bind `[::1]`, which would break `d_test`'s `[::1]` noVNC check ([../../env.rc](../../env.rc#L1416)) unless `d_test`/`d_screenshots` reset `d_net=''`. Also check `"from another machine"` messages in `d_vnc`/`d_novnc`/`d_ssh` when `d_bind=127.0.0.1`.
   - **Real-host LAN verification:** Nested tests cannot verify whether an `--internal` container can reach the host's real LAN IP or LAN peers; that negative test must run on a real host.

### 4.2 Part B Concerns (`container/openshell/`, `d_net=openshell`)

1. **Architectural mismatch with `ai-openshell/openshell` (formerly `NVIDIA/OpenShell`):**
   - OpenShell's Podman driver (`openshell-driver-podman`) is driven by the OpenShell gateway over the `libpod` socket and expects to launch and own both `openshell-sandbox` and `openshell-supervisor`.
   - The shared socket (`/.openshell/channel/control/control.sock`) is an internal OpenShell RPC/control channel with `SO_PEERCRED` UID verification, not a standard `HTTPS_PROXY` socket that desktop apps can speak directly. In OpenShell, an in-sandbox runtime/shim bridges traffic and enforces per-binary and Landlock rules.
   - Standalone `openshell-supervisor` pairing with an unmodified `vnc-desktop` container, `arm64` image availability, and rootless `keep-id` UID matching (`USER_UID` vs supervisor UID) are all unverified.
2. **TLS MITM & CA trust without root:**
   - Both API key header injection and read-only GitHub enforcement require HTTPS MITM TLS termination.
   - Without general root (`update-ca-certificates`), trust stores across a desktop are fragmented (`curl`/OpenSSL, Python `certifi`/`uv`, Node `NODE_EXTRA_CA_CERTS`, Go/Rust, Chrome/Electron `~/.pki/nssdb` via `certutil`). Writing an ephemeral CA into `~/.pki/nssdb` also pollutes persistent/shared `$d_home` volumes, and apps with certificate pinning will break under MITM.
3. **GUI Electron apps & CLIs ignoring `HTTPS_PROXY`:**
   - Under `d_net=isolated`, any Electron app, Node `fetch`/`undici` CLI, or WebSocket/gRPC tool that ignores `HTTP_PROXY`/`HTTPS_PROXY` fails completely. `NO_PROXY=127.0.0.1,localhost,::1` must also be set so local VNC/noVNC/Dropbear/IPC traffic stays local.
4. **OAuth/subscription agents & secret hygiene:**
   - Antigravity, Claude Desktop, Claude Code (subscription), ChatGPT/Codex, and `gh` commonly use interactive OAuth tokens in `$HOME`/keyring rather than static bearer API keys.
   - API-key brokering also requires injecting opaque placeholder tokens into the container env so SDKs emit an auth header for the proxy to swap.
   - Host secrets must never be passed to `$d_name-openshell` via `podman run -e` (leaks into `echo`, `ps`, `podman inspect`); use `podman secret` or mode-600 files.
5. **Starter `agent-dev.yaml` allowlist gaps:**
   - Distro package managers redirect across mirror/CDN domains beyond `ubuntu.com`/`debian.org`/`fedoraproject.org`/`archlinux.org`.
   - GitHub releases and `uv` Python downloads redirect to `objects.githubusercontent.com` / `release-assets.githubusercontent.com`.
   - Antigravity requires additional Google auth / Cloud Code endpoints beyond `generativelanguage.googleapis.com`.
6. **Companion lifecycle (`$d_name-openshell`):**
   - Logging out of the desktop (exiting `start.sh`) or running `podman stop $d_name` leaves `$d_name-openshell` orphaned; `podman start $d_name` (and `d_test`'s restart check) will not revive a stopped companion.
   - `d_rm` / `_d_rm` must tear down `$d_name-openshell`, its socket volume, its internal network, and any temporary secrets even when `d_net` is unset.

### 4.3 Direction When Resumed

0. **Pods are done (2026-12-14):** `container/pod/env.rc` (`d_pod=NAME`, `d_pod_ports`, `d_pod_create`, `d_pod_ls`, `d_pod_rm`) through a generic `d_run` hook, `_d_run_net`, which rewrites the run's `-p` options and `d_run_opts` for one run. `container/network/` (`d_net`) should override the same hook; a pod sidecar (e.g. a `CONNECT` allowlist proxy) is now one `podman run --pod` away. See the `runtime-and-env` skill.
1. **Broaden networking design to include `podman pod`s and other topologies:** Evaluate `podman pod` support (shared pod network namespace for sidecar proxies, local model/DB services, and unified `podman pod stop/start/rm` companion lifecycle) alongside `d_net` before finalizing the `container/network/` interface.
2. **Decouple Phase 1 from Phase 2:** Implement core networking (`container/network/env.rc`) independently of OpenShell.
3. **Gate Phase 2 on a real Podman 5 host spike (`amd64` + `arm64`):** Verify whether `openshell-supervisor` can govern an unmodified desktop container; if not, consider a simpler non-MITM HTTP `CONNECT` allowlist proxy sidecar (or pod sidecar) on `--internal` as a stepping stone.

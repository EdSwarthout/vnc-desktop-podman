# Networking Plan: Private Networks & NVIDIA OpenShell Integration

## 1. Overview & Security Goals

By default, rootless Podman runs `vnc-desktop-podman` containers on `pasta` (Podman 5) or `slirp4netns` / CNI (Podman 4.9):
- **Inbound:** Published VNC (`6900+N`), noVNC (`6080+N`), optional SSH (`+1000`), and optional RDP (`7450+N`) bind to all host interfaces (`0.0.0.0` / `[::]`) unless `d_bind=127.0.0.1` is set in `.env`.
- **Outbound (Egress):** Inside the container, processes have **unrestricted outbound network access** to the internet and local LAN (anything the host user can reach).
- **Secrets:** API keys (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `NVIDIA_API_KEY`, `GITHUB_TOKEN`, OAuth tokens in `~/.claude` / `~/.config`) typically live directly inside the container's `$HOME`, readable by any autonomous agent or untrusted dependency running in that container.

When running autonomous AI agents or sensitive local workloads, two high-value networking modes are needed:
1. **Private Network (`d_net=isolated` / `d_net=priv:<name>`):**
   - Air-gapped VNC desktops (inbound VNC/noVNC/SSH from host `127.0.0.1` works, **zero internet/LAN egress**), OR
   - Multi-container private enclaves (an agent desktop + local inference server like vLLM/Ollama, local Git server, or Postgres DB communicating over a private virtual network with DNS, isolated from the outside internet and/or other containers).
2. **NVIDIA OpenShell Network (`container/openshell/`):**
   - Integrating [NVIDIA OpenShell](https://github.com/NVIDIA/OpenShell)—NVIDIA's open-source governed sandbox & network proxy for autonomous coding agents—providing **default-deny L7 egress policies (YAML)** and **zero-exposure credential brokering** (injecting API headers in an external supervisor proxy so raw API keys never enter the agent environment).

---

## 2. Part A: Private Networks (`container/network/env.rc`)

### 2.1 Why `--network=none` Alone Doesn't Work for VNC Desktops
If you pass `podman run --network=none`, the container only has a loopback `lo` interface and **Podman cannot publish `-p <host>:5901` or `-p <host>:6080`**—meaning neither `d_vnc`, `d_novnc`, nor `d_ssh` can connect from the host!

### 2.2 Three Clean Rootless Private Network Modes

We can implement a clean `d_net` setting in a self-contained `container/network/env.rc`:

| `d_net` Mode | Inbound (Host → VNC/noVNC/SSH) | Outbound (Container → Internet/LAN) | Container ↔ Container | Implementation |
|---|---|---|---|---|
| **Default (`""`)** | `d_bind` (LAN or `127.0.0.1`) | Allowed (via `pasta`) | Via host published ports | Standard Podman `pasta` |
| **`isolated` (Air-gapped VNC)** | Allowed on `127.0.0.1` **only** | **Blocked (0 egress!)** | Blocked | `d_bind=127.0.0.1` + `--network=pasta:--no-net` *(or internal Podman bridge `podman network create --internal vnc-isolated`)* |
| **`priv` / `priv:<name>` (Private Enclave)** | Allowed on `127.0.0.1` (or `d_bind`) | **Blocked** (`--internal`) | **Allowed + DNS** (`<d_name>.dns.podman`) | `podman network create --internal vnc-priv-<name>` (Netavark + `aardvark-dns`) |
| **`enclave:<name>` (NATed Team Network)** | Allowed on `127.0.0.1` (or `d_bind`) | Allowed (Internet NAT) | **Allowed + DNS** between members of `<name>` | `podman network create vnc-enclave-<name>` |

#### Key Technical Verification Points for Private Networks
1. **Testing `podman network create --internal` vs `pasta` with Port Publishing on Podman 5:**
   - On Podman 5 (`netavark` + `pasta` rootless netns), `podman network create --internal vnc-priv` creates an isolated bridge with **no default route / no WAN NAT**, while rootless port forwarding (`rootlessport` / `pasta` port forwarder) **still forwards host `127.0.0.1:<h_port>` into the container's `:5901` / `:6080` / `:2222`**!
   - Multiple containers attached to `vnc-priv` resolve each other by container name via `aardvark-dns` (e.g., `u26-gnome-agy-7201` can reach a local `vllm` or `postgres` container on `http://vllm:8000` while being 100% air-gapped from the internet!).
   - *Fallback / Verification:* Test whether `--internal` blocks LAN subnet routes as well as WAN default route; if host-subnet traffic needs explicit drop rules or `pasta` flags (`--no-map-gw`, `--dns-none`), wrap and verify with automated `curl`/`ping` negative assertions in `d_test`!
2. **Podman 4.9 Caveat (NGC Ubuntu 24.04 Nested & DGX Spark Host):**
   - As documented in [TODO.md](../../TODO.md#L6-L36), Podman 4.9 requires `slirp4netns` + `/run/user/$UID` for user-created bridge networks (`podman network create`), which fails inside nested Ubuntu 24.04 containers (and stays on CNI until NGC moves to Ubuntu 26.04).
   - **Solution:**
     - **Host-side (`d_net=priv`):** Works on any Podman 5 host (Ubuntu 26.04, Fedora 45, Arch, Debian 13)—even when the *container image* inside is an NGC Ubuntu 24.04 image (`nvpt`, `nvjax`, `nvcdl`)! Because outer networking is set up by **host** Podman!
     - **Nested-side (`$container` set on NGC 24.04):** Detect Podman < 5 in `container/network/env.rc` and fail fast with a clear message (or fall back to pasta single-container options).
3. **Resolving the `TODO.md` `pasta:-T,5201,--map-gw` Investigation:**
   - Include a spike task to resolve [TODO.md](../../TODO.md#L63-L75) (`iperf3` to parent port 5201): test `host.containers.internal` with `--network=pasta:--map-gw` vs `-T` vs `-t` (`-T` maps container→host loopback TCP, whereas if the parent server bound only a non-loopback IP or IPv6 `::1` vs `127.0.0.1`, `-T` misses it) on Podman 5 (`ubuntu:26.04`) both top-level and nested, and provide a clean `d_host_ports=(8000 11434)` helper for exposing specific host services (like a host Ollama/vLLM port!) into an otherwise isolated container!

---

## 3. Part B: NVIDIA OpenShell Network Integration

### 3.1 What NVIDIA OpenShell Is & How Its Podman Driver Works
[NVIDIA OpenShell](https://github.com/NVIDIA/OpenShell) is an open-source governed runtime for autonomous AI agents (`claude`, `opencode`, `codex`, `copilot`, custom Python agents). Under the hood, OpenShell's **Podman compute driver** splits execution into two containers:

```mermaid
flowchart LR
    Host["Host User (VNC / noVNC / CLI)"]
    subgraph Sandbox["OpenShell Podman Sandbox"]
        Work["Workload Container (network=none)\nAI Agent + Code + Landlock FS policy"]
        Sup["openshell-supervisor Container\nYAML Policy Engine + L7 Proxy + Credential Broker"]
        Sock["Shared Volume:\n/.openshell/channel/control/control.sock"]
        Work <-->|"Unix Socket / Proxy"| Sock <--> Sup
    end
    Internet["Approved HTTPS Endpoints\n(api.anthropic.com, api.github.com,\nintegrate.api.nvidia.com, pypi.org)"]
    Host -->|"VNC :5901 / noVNC :6080\n(127.0.0.1 only)"| Work
    Sup -->|"Injects Bearer API Keys on egress\n+ OCSF Audit Logs"| Internet
```

Key security properties of OpenShell:
1. **Default-Deny L7 Network Policy (YAML):** Outbound connections are denied unless explicitly matched by `(binary path, destination host, port, protocol/REST method)`—for example allowing `/usr/bin/git` and `gh` to read `github.com:443`, `uv` to read `pypi.org:443`, and `claude` to POST to `api.anthropic.com:443`, while blocking `curl https://evil.example`!
2. **Zero-Exposure Credential Brokering:** Raw secrets (`NVIDIA_API_KEY`, `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GITHUB_TOKEN`) live **only in the OpenShell gateway/supervisor**, never in the workload container's environment or `$HOME`. Even if prompt injection tricks an agent into running `env` or reading `~/.config`, there are no raw API keys to exfiltrate!
3. **Kernel Enforcement:** Landlock LSM filesystem policies + process/binary attestation + structured OCSF security logs (`[OCSF] NET:OPEN DENIED ...`).

---

### 3.2 Two Complementary Ways to Integrate OpenShell with `vnc-desktop-podman`

Because `vnc-desktop-podman` is *both* a desktop environment where users run CLI/GUI agents *inside* the container **and** a container launcher (`env.rc`) on the host, there are **two distinct architectures**—and both are valuable!

#### Architecture 1: In-Container OpenShell (Running `openshell` *inside* a VNC Desktop Instance)
*Use case:* You log into your `u26-gnome-agy-7201` (or `nvpt`) desktop over VNC/noVNC, open a terminal, and launch an autonomous coding agent (`openshell sandbox create ...` wrapping Claude Code, OpenCode, or Codex) on a specific git repo in `~/Projects/foo` so the agent cannot touch the rest of `$HOME` or make unapproved network calls!

- **Prerequisites inside the VNC container:**
  1. **Podman 5.x + Active User Socket:** OpenShell's rootless Podman driver requires Podman 5.x and `unix://$XDG_RUNTIME_DIR/podman/podman.sock` (the exact same `vnc-podman-sock` helper from [Plan 04](04-podman-nested-and-desktop.md)!).
     - *Distro fit:* Works natively on **Ubuntu 26.04**, **Debian 13**, **Fedora 45**, and **Arch Linux** (all ship Podman 5.x!).
     - *NGC Ubuntu 24.04 constraint:* Current NGC 24.04 ships Podman 4.9.3 (`TODO.md`); in-container OpenShell on NGC awaits NGC moving to Ubuntu 26.04 (or uses Architecture 2 on a Podman 5 host!).
  2. **Cgroups v2 & Landlock Check in Nested Rootless Podman:**
     - Note that `nested.conf` sets `cgroups = "disabled"` inside outer containers (no systemd cgroup delegation). We must test whether `openshell sandbox create --driver podman` requires cgroup v2 controllers on nested containers or works with `cgroups = "disabled"`, and whether the outer Podman default seccomp profile allows `landlock_create_ruleset` / `landlock_add_rule` / `landlock_restrict_self` syscalls (Podman's default seccomp profile on modern `containers/common` allows Landlock syscalls; verify inside `d_test`!).
  3. **Delivery:** Add `install_openshell` to `container/cli-installers/` (or bake `openshell` + `vnc-podman-sock` into `container/openshell/`) along with starter YAML policy templates (`policies/{claude,opencode,codex,nvidia-nim,python-uv}.yaml`).

#### Architecture 2: Host-Level OpenShell Network Mode (`d_net=openshell` for the VNC Desktop Container Itself!)
*Use case:* The **entire `vnc-desktop-podman` container** is treated as an untrusted AI agent workstation! You want a GUI desktop (`gnome-antigravity`, `gnome-claude`, `lxqt-opencode`, `nvpt:gnome-antigravity` **with full host NVIDIA GPU CDI `d_gpu=1`!**) whose outbound internet traffic is 100% governed by OpenShell's YAML policy and credential broker on the **host**!

- **Why Architecture 2 is Extra Powerful (Especially for NVIDIA NGC + GUI Electron Agents):**
  - Runs on **host** Podman 5 (with real `systemd --user` `podman.socket` and real cgroups v2, even when running an Ubuntu 24.04 NGC `nvpt` container!).
  - Full **NVIDIA GPU (`--device nvidia.com/gpu=all`)** access works inside the desktop workload because it's a top-level container, not nested!
  - Protects host LAN & secrets even from **GUI Electron agents** (Antigravity, Cursor, Claude Desktop, OpenCode Desktop, Chrome) running inside the VNC session!

- **Solving the Inbound VNC Port Challenge in Architecture 2:**
  - In stock OpenShell, the workload container runs with `--network=none`, which blocks `-p 7201:5901` / `-p 6381:6080`.
  - **Two clean solutions to preserve `d_vnc`, `d_novnc`, and `d_ssh` while keeping 0 raw egress:**
    1. **Unix-Socket / Sidecar Forwarder (Zero network interface in workload!):**
       - Mount a host-only runtime directory `-v $d_home/.run-vnc:/run/vnc-host` into the workload container (or a lightweight `socat` / `websockify` host/pod bridge). Inside the container, `websockify` / `Xtigervnc -rfbunixpath /run/vnc-host/vnc.sock` listens on a Unix domain socket (or pod loopback shared *only* with a VNC ingress forwarder container that has `--network=pasta:--no-net` and `-p 127.0.0.1:7201:5901 -p 127.0.0.1:6381:6080`), while all outbound HTTP/HTTPS traffic from the workload goes solely through `/.openshell/channel/control/control.sock` → `openshell-supervisor`!
    2. **OpenShell Pod / Internal Bridge + Proxy Env (`HTTP_PROXY` / `HTTPS_PROXY` + `SSL_CERT_FILE`):**
       - Place the VNC desktop container on an `--internal` Podman network (`d_net=isolated`: host `127.0.0.1` `-p` ports work for VNC/noVNC/SSH, **zero direct external routing**!) and attach the `openshell-supervisor` proxy container (or OpenShell's unix control socket) as the **only** bridge to the internet!
       - Notice how cleanly Solution 2 composes with **Part A (`d_net=isolated`)**:
         - The kernel/netavark `--internal` network guarantees **default-deny at L3/L4** (no binary can bypass the proxy via raw sockets or DNS tunneling!), while `d_vnc`, `d_novnc`, and `d_ssh` continue working unchanged on `127.0.0.1`!
         - The OpenShell supervisor proxy enforces **YAML L7 domain/method/binary policies**, logs OCSF events, and **injects API credentials** on the fly!

---

## 4. Curated Starter Policy Profiles (`container/openshell/policies/`)

To make OpenShell practical out of the box for `vnc-desktop-podman` users (avoiding "everything breaks on first boot"), ship composable YAML policy profiles:

1. **`base-dev.yaml`:** Read-only package downloads (`pypi.org`, `files.pythonhosted.org`, `registry.npmjs.org`, `crates.io`, Ubuntu/Debian/Fedora/Arch mirrors for `vnc-pkg`).
2. **`github-readonly.yaml` / `github-pr.yaml`:** `github.com:443` and `api.github.com:443` (`read-only` by default; opt-in `read-write` with brokered `GITHUB_TOKEN` and never direct push to `main`).
3. **`agent-providers.yaml`:** Brokered API credential profiles for:
   - **NVIDIA NIM / Build** (`integrate.api.nvidia.com:443`, `NVIDIA_API_KEY`)
   - **Anthropic** (`api.anthropic.com:443`, `ANTHROPIC_API_KEY`)
   - **OpenAI / Codex** (`api.openai.com:443`, `OPENAI_API_KEY`)
   - **Google Gemini / Antigravity** (`generativelanguage.googleapis.com:443`, OAuth/API endpoints)
   - **xAI Grok** (`api.x.ai:443`, `XAI_API_KEY`)

---

## 5. Phased Roadmap & Research Spike Checklist

1. **Phase 1 — Private Network Layer (`container/network/env.rc`):**
   - Test & validate `d_net=isolated` (air-gapped VNC, `127.0.0.1` inbound only, 0 WAN/LAN egress) and `d_net=priv:<name>` (`podman network create --internal` multi-container enclave with `aardvark-dns`) on Podman 5.
   - Resolve & document the `pasta` host-port (`5201` / `host.containers.internal`) recipe from `TODO.md`, adding `d_host_ports=()` support.
   - Add automated egress-blocked + VNC-reachable verification tests.
2. **Phase 2 — OpenShell Feasibility Spike (In-Container vs Host-Level):**
   - Install `openshell` in a throwaway Ubuntu 26.04 instance (`u26`) with `vnc-podman-sock` running:
     - Verify `openshell` binary availability on `amd64` and `arm64`.
     - Test `openshell sandbox create` nested inside rootless Podman (`cgroups = "disabled"`, Landlock syscalls under default seccomp).
   - Test Host-Level `d_net=openshell` pairing a `d_net=isolated` VNC desktop with an `openshell-supervisor` egress proxy + credential injection.
3. **Phase 3 — Self-Contained `container/openshell/` Layer & Docs:**
   - Package `install_openshell` CLI installer + `container/openshell/{env.rc,policies/,README.md}` + section in `docs/NVIDIA-NGC-Getting-Started.md` showing how to run NGC GPU agent desktops with zero-exposure API keys and L7 egress policies!

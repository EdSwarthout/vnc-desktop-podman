# Getting Started with NVIDIA NGC Desktops

Run GPU-accelerated Linux desktops built on NVIDIA's official **NGC**
containers (**PyTorch**, **JAX**, and **CUDA Deep Learning Base** on Ubuntu 26.04)
inside rootless
Podman, accessible from a web browser (noVNC), a TigerVNC client, or SSH — with Google
Chrome, JupyterLab, `uv`, nested rootless Podman, and optional **Google Antigravity**
agent tooling ready out of the box on both **amd64** and **arm64** (including the NVIDIA
DGX Spark).

For full repository documentation, see the [user guide](README.md). For Antigravity-specific
packaging details, see [container/antigravity/README.md](../container/antigravity/README.md).

---

## 1. Pick Your NGC Distro and Desktop

Each NGC image is a three-layer build:

1. **Layer 1 — `browser`** (`container/nvidia/Containerfile`): NVIDIA's NGC image plus
   TigerVNC/noVNC, Google Chrome, Dropbear SSH (keys only), `uv` in user-writable
   `/opt/uv`, coding-agent CLI and server installers (`install_cli_agy`,
   `install_cli_claude`, `install_cli_opencode`, `install_cli_codex`,
   `install_cli_grok`, `install_server_t3code`), nested
   rootless Podman, `vnc-pkg`, and the distro's ML/CUDA Python stack.
2. **Layer 2 — Desktop**: `lxqt` (lightweight) or `gnome` (GNOME Flashback).
3. **Layer 3 — Agent Desktop** (optional): `lxqt-antigravity` (`lxqt-agy`) or
   `gnome-antigravity` (`gnome-agy`), adding the Google Antigravity desktop App and
   Python SDK in `/opt/venv` with NGC's GPU packages kept visible.

| `d_distro` | Upstream NGC Image | Pre-installed ML / CUDA Stack | Prebuilt on GHCR |
|------------|--------------------|-------------------------------|------------------|
| `nvpt` | `nvcr.io/nvidia/pytorch:26.12-py3` (Ubuntu 26.04) | PyTorch, `torchaudio` (CUDA), `torchcodec` + `ffmpeg`, Hugging Face (`transformers`, `datasets`, `diffusers`, `accelerate`, `sentence-transformers`), Keras 3 (`torch` backend), `visualkeras`, `netron`, `librosa`, `openai`, JupyterLab | `gnome-antigravity` |
| `nvjax` | `nvcr.io/nvidia/jax:26.12-py3` (Ubuntu 26.04) | JAX / XLA, JupyterLab, `jupytext`, `pytest`, `matplotlib`, `rich` | `gnome-antigravity` |
| `nvcdl` | `nvcr.io/nvidia/cuda-dl-base:26.12-cuda13.5-devel-ubuntu26.04` (Ubuntu 26.04) | CUDA 13.5 `devel` (`nvcc`), cuDNN, NCCL, TensorRT, `cupy-cuda13x`, `nvidia-cudnn-frontend`, JupyterLab, `jupytext` (no PyTorch/JAX — bring your own stack) | `gnome-antigravity` |

> Check [container/nvidia/env.rc](../container/nvidia/env.rc) for the current NGC release
> tag and the NVIDIA Frameworks Support Matrix for exact CUDA, cuDNN, NCCL, and Python
> versions in that release.

---

## 2. Host Prerequisites (One-Time GPU CDI Setup)

You need a Linux host (`amd64` or `arm64`) with **rootless Podman**, NVIDIA drivers, and
**`nvidia-container-toolkit`** (1.20+ recommended).

Podman passes NVIDIA GPUs into rootless containers via **CDI** (Container Device
Interface, `--device nvidia.com/gpu=all`). Configure two flags in
`/etc/nvidia-container-toolkit/nvidia-cdi-refresh.env` so both **nested rootless Podman**
and **Ubuntu 24.04's Podman 4.9** (e.g. DGX Spark) work cleanly:

```bash
printf '%s\n' \
    NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification \
    NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes |
    sudo tee -a /etc/nvidia-container-toolkit/nvidia-cdi-refresh.env

# Remove any stale /etc/cdi specs (Podman reads /etc/cdi alongside /run/cdi)
sudo rm -f /etc/cdi/nvidia.yaml /etc/cdi/nvidia.json

# Regenerate /run/cdi/nvidia.yaml
sudo systemctl restart nvidia-cdi-refresh.service

# Verify GPU access from rootless Podman
podman run --rm --device nvidia.com/gpu=all ubuntu nvidia-smi -L
```

- `disable-device-node-modification` avoids mounting over `/proc/driver/nvidia/params`,
  which otherwise breaks nested containers inside your desktop.
- `no-additional-gids-for-device-nodes` avoids `unresolvable CDI devices nvidia.com/gpu=all`
  on Ubuntu 24.04's Podman 4.9.

See [Distros → NVIDIA NGC](README.md#distros) in the user guide for full host CDI notes.

---

## 3. Quick Start: Pull a Prebuilt Image from GHCR (Fastest)

Multi-arch (`amd64` and `arm64`) `gnome-antigravity` images for `nvpt`, `nvjax`, and
`nvcdl` are published to GitHub Container Registry, so you can start without a local
build.

### Step 1: Clone the repo and create `.env`

```bash
git clone https://github.com/EdSwarthout/vnc-desktop-podman.git
cd vnc-desktop-podman
```

Create a mode-`600` `.env` file (gitignored, stays on the host) with your VNC password
(TigerVNC uses the first 8 characters) and optional data directory (`d_dir`):

```bash
cat > .env <<'EOF'
export VNC_PASSWORD=yourpass
# Optional: where instance home directories live (default: ~/.local/share/vnc-desktop)
# d_dir=/srv/containers
# Optional: bind ports to localhost only on untrusted networks
# d_bind=127.0.0.1
EOF
chmod 600 .env
```

> **Host UID/GID check (important for GHCR images):** Prebuilt GHCR images use container
> user `ed` (`1001:1001`). Run `id -u` on your host:
> - If your UID/GID is **not** `1001:1001` (for example `1000:1000` on standard Ubuntu or
>   DGX Spark), add these two lines to `.env` so your host user maps cleanly to `1001:1001`
>   (works both standalone and with `d_pod`):
>   ```bash
>   d_user=ed
>   d_podrun_opts=("--userns=keep-id:uid=1001,gid=1001")
>   ```
> - Alternatively, [build locally](#4-or-build-locally-custom-uidgid-or-plain-desktops)
>   with `d_build`, which bakes your own host username and UID/GID into the image.

### Step 2: Load helpers, pull, and run

```bash
source env.rc

# Pick nvpt (PyTorch), nvjax (JAX), or nvcdl (CUDA-DL)
d_distro=nvpt d_target=gnome-antigravity d_pull

# Select instance number 1 and start it (GPU + 8g /dev/shm + ulimits are automatic)
d_select 1
d_distro=nvpt d_target=gnome-antigravity d_run

# Open in your browser (prints the remote https://<host>:6381/vnc.html URL too)
d_distro=nvpt d_target=gnome-antigravity d_novnc
```

Or connect with a native TigerVNC viewer:

```bash
d_distro=nvpt d_target=gnome-antigravity d_vnc
```

> **Tip:** `d_select N` only selects the instance number (`1..49`). Either pass
> `d_distro=... d_target=...` on each command, or set them once in your current shell (or
> `.env`) so every `d_*` command targets that image:
> ```bash
> d_distro=nvpt d_target=gnome-agy
> d_select 1
> d_run
> d_novnc
> ```

### Step 3 (Optional): Enable SSH access

Every NGC image includes a key-only Dropbear SSH server (no passwords, no root). Start
with `d_ssh=1` to publish SSH on `VNC_PORT + 1000`:

```bash
d_distro=nvpt d_target=gnome-agy d_ssh=1 d_run
d_distro=nvpt d_target=gnome-agy d_ssh_enroll
d_distro=nvpt d_target=gnome-agy d_ssh
```

You can also forward JupyterLab or TensorBoard over SSH without exposing extra container
ports:

```bash
d_distro=nvpt d_target=gnome-agy d_ssh -L 8888:127.0.0.1:8888
```

---

## 4. Or Build Locally (Custom UID/GID or Plain Desktops)

If you want your own host username/UID baked in, prefer lightweight **LXQt** (`lxqt` or
`lxqt-antigravity`), or want a plain desktop without Antigravity:

```bash
source env.rc

# NGC distros share the ubuntu apt cache so .debs are downloaded once
mkdir -p "$d_dir/apt-cache-ubuntu/archives"

# Plain LXQt desktop with PyTorch (builds browser -> lxqt)
d_distro=nvpt d_target=lxqt d_build
d_select 1
d_distro=nvpt d_target=lxqt d_run
d_distro=nvpt d_target=lxqt d_novnc

# Or JAX + GNOME + Antigravity (builds browser -> gnome -> gnome-antigravity)
d_distro=nvjax d_target=gnome-agy d_build
d_select 2
d_distro=nvjax d_target=gnome-agy d_run
```

> `d_target` accepts both full (`gnome-antigravity`, `lxqt-antigravity`) and short
> (`gnome-agy`, `lxqt-agy`) names.

---

## 5. Ports and Running Multiple Instances Side by Side

Each instance gets its own container name, hostname, ports, and host-mounted home
directory under `$d_dir/<instance-name>`:

| Distro & Target | Instance Name (for `N`) | VNC | noVNC (HTTPS) | SSH (`d_ssh=1`) |
|-----------------|-------------------------|-----|---------------|-----------------|
| `nvpt` + `lxqt` or `gnome` | `nvpt2612-<desktop>-<7600+N>` | `7600+N` | `6780+N` | `8600+N` |
| `nvjax` + `lxqt` or `gnome` | `nvjax2612-<desktop>-<7650+N>` | `7650+N` | `6830+N` | `8650+N` |
| `nvcdl` + `lxqt` or `gnome` | `nvcdl2612-<desktop>-<7700+N>` | `7700+N` | `6730+N` | `8700+N` |
| Any NGC + `*-antigravity` (`*-agy`) | `nv{pt,jax,cdl}2612-<desktop>-agy-<7200+N>` | `7200+N` | `6380+N` | `8200+N` |

**Avoiding port collisions:** All `*-antigravity` targets share the `7200+N` / `6380+N`
agent port range across distros. To run `nvpt` `gnome-agy` and `nvjax` `gnome-agy` at the
same time, pick different instance numbers (`d_select 1` vs `d_select 2`, or use
`d_run_new` to auto-select the next unused number).

---

## 6. How `d_run` Maps Standard NVIDIA NGC Flags

When following tutorials from the *NVIDIA Containers For Deep Learning Frameworks User
Guide*, standard `docker run` flags map automatically to `d_run`:

| Standard NGC `docker run` Flag | Handled in `vnc-desktop-podman` |
|--------------------------------|---------------------------------|
| `--gpus all` | Automatic via `d_gpu=auto` (`--device nvidia.com/gpu=all` when CDI is present; set `d_gpu=0` for CPU-only, `d_gpu=1` to require a GPU) |
| `--ipc=host` / `--shm-size=...` | Automatic `--shm-size=8g` (override with `d_nvidia_shm_size=16g` in `.env` or per command) |
| `--ulimit memlock=-1 --ulimit stack=67108864` | Automatic on every NGC `d_run` and `d_run_cmd` |
| `-v $PWD:/workspace` | Your instance home `$d_dir/<instance>` is already bind-mounted at `/home/$d_user` |

---

## 7. Verify Your GPU and ML Stack

Open a terminal inside the desktop (or connect with `d_ssh` / `d_exec -it bash`) and check
GPU access:

```bash
nvidia-smi
```

Quick framework smoke tests:

```bash
# nvpt (PyTorch)
python3 -c 'import torch, torchaudio, transformers; print(torch.__version__, "CUDA:", torch.cuda.is_available(), torch.cuda.get_device_name(0))'

# nvjax (JAX)
python3 -c 'import jax; print(jax.__version__, jax.devices())'

# nvcdl (CUDA-DL)
nvcc --version && python3 -c 'import cudnn, cupy as cp; v = cudnn.backend_version(); h = cudnn.create_handle(); cudnn.destroy_handle(h); print("CuPy:", cp.__version__, "GPUs:", cp.cuda.runtime.getDeviceCount(), "cuDNN:", v)'
```

From the host, you can also run the automated NGC test suite (`tests/nvidia.sh` plus VNC,
noVNC, screen-lock, and nested Podman checks) on a throwaway instance number:

```bash
d_distro=nvpt d_test 20 gnome-antigravity
```

> **Note on nested containers:** Nested rootless Podman works inside your NGC desktop,
> but nested containers do not receive `/dev/nvidiactl` (no GPU passthrough inside nested
> instances). Always run GPU/CUDA verification in the host-level instance.

---

## 8. Python Environments, JupyterLab, and Persistence

### What persists across rebuilds?

- **Persists automatically:** Everything in your home directory (`$HOME` is bind-mounted
  from `$d_dir/<instance>` on the host) — code, notebooks, `~/.bashrc`, SSH keys, Chrome
  profile, `agy` CLI, and any `uv` virtual environments you create under `$HOME`.
- **Lives in the image layer (resets on `d_run` after rebuild/pull unless committed):**
  System packages installed via `vnc-pkg` and packages added to `/opt/venv` (in
  `*-antigravity` images).

### Protecting NGC's pinned GPU stack (`PIP_CONSTRAINT` / `UV_CONSTRAINT`)

In `nvpt` and `nvjax`, `/etc/pip/constraint.txt` pins NGC's CUDA-built `torch` / `jax`
stack and `numpy`, and both `PIP_CONSTRAINT` and `UV_CONSTRAINT` point to it. That stops
`pip install --user` or `uv pip install` from accidentally replacing NGC's optimized GPU
packages with generic CPU wheels from PyPI.

**Recommended pattern for persistent per-project Python environments:** create a `uv`
venv inside `$HOME` with `--system-site-packages` so it survives rebuilds *and* inherits
NGC's GPU stack:

```bash
uv venv --system-site-packages ~/venvs/myproj
source ~/venvs/myproj/bin/activate
uv pip install wandb einops    # respects /etc/pip/constraint.txt automatically
```

Only clear the constraints (`PIP_CONSTRAINT= UV_CONSTRAINT=`) if you intentionally want a
completely isolated venv with a different PyTorch/JAX version.

### Installing OS packages without general `sudo`

Containers have no general root access (`sudo -n true` is intentionally refused). Use
`vnc-pkg` inside the container for validated Ubuntu repository packages, then snapshot the
container from the host if you want to keep them across `d_run` restarts:

```bash
# Inside the container:
vnc-pkg install htop nvtop

# On the host (saves to the instance's own committed image tag):
d_distro=nvpt d_target=gnome-agy d_commit
```

### Launching JupyterLab

Inside the desktop terminal, start JupyterLab on loopback and open it in the instance's
Chrome (or forward port `8888` over `d_ssh -L 8888:127.0.0.1:8888` to open it in your
host browser):

```bash
jupyter lab --ip=127.0.0.1 --port=8888 --no-browser
```

### Seeding dotfiles into new homes (`d_user_files`)

To copy your own dotfiles into newly created homes on pulled or built images without
rebuilding the ML stack, place them under `user_files/common/` or `user_files/<distro>/`
and run:

```bash
d_distro=nvpt d_target=gnome-agy d_build_user_files
```

---

## 9. Tips for Using the Google Antigravity Agent on NGC Desktops

The `*-antigravity` NGC images give you **three Antigravity surfaces** sharing the same
GPU workspace and home directory. (The standalone VS Code-based Antigravity IDE is not
included.)

### Choose the right surface for the task

1. **Antigravity Desktop App (GUI command center)**
   - Launch from **Applications → Development → Antigravity**, run `antigravity` in a
     terminal, or launch it directly from the host with session environment attached:
     ```bash
     d_distro=nvpt d_target=gnome-agy d_exec -s -d antigravity
     ```
   - Best for running **parallel conversations** across projects, inspecting diffs and
     artifacts, scheduling recurring checks, and **pasting screenshots or training curves**
     (e.g., TensorBoard/matplotlib PNGs) straight into the chat canvas for visual debugging.
   - Sign-in opens the container's Google Chrome and stores credentials under `~/.config`
     via `--password-store=basic`, so your login persists across container restarts and
     image updates. On `gnome-antigravity`, Chrome's first launch in a new home shows
     GNOME's **"Choose password for new keyring"** prompt (set a password to encrypt
     Chrome's saved passwords and cookies, or leave it blank to skip unlock prompts; see
     [Inside the container](README.md#inside-the-container)).

2. **Antigravity CLI (`agy`) — terminal workflow**
   - Install once per home directory (lives in `~/.local/bin/agy`, persists across
     rebuilds, and updates itself):
     ```bash
     install_cli_agy
     agy
     ```
   - Best for lightweight sessions over `d_ssh` or inside a `tmux` split next to
     `watch -n 1 nvidia-smi` and training logs.
   - Configuration lives in `~/.gemini/antigravity-cli/settings.json`; type `/help` inside
     `agy` to see available slash commands.

3. **Antigravity Python SDK (`google-antigravity`) — programmatic agents with GPU access**
   - Pre-installed in `/opt/venv` (first on `PATH`, created with `--system-site-packages`),
     so `python3` imports `google.antigravity` right alongside `torch`, `jax`, or `cupy`:
     ```python
     import asyncio
     import torch
     from google.antigravity import Agent, LocalAgentConfig, CapabilitiesConfig

     async def main():
         print("GPU:", torch.cuda.get_device_name(0))
         config = LocalAgentConfig(
             system_instructions="You are an ML engineering assistant.",
             capabilities=CapabilitiesConfig(),  # omit for read-only mode
         )
         async with Agent(config) as agent:
             response = await agent.chat("Inspect the current directory and summarize any training scripts.")
             async for token in response:
                 print(token, end="", flush=True)
             print()

     asyncio.run(main())
     ```
   - Set `GEMINI_API_KEY` (or configure Vertex AI per the
     [antigravity-sdk-python](https://github.com/google-antigravity/antigravity-sdk-python)
     README) before running SDK scripts.

### Container-specific tips for smoother Antigravity sessions

- **Electron `--use-angle=swiftshader` does not affect CUDA:** `/usr/local/bin/antigravity`
  (like Chrome's wrapper) passes `--use-angle=swiftshader` on Xvnc so the Electron UI keeps
  GaneshGL compositing and WebGL 2 via bundled SwiftShader Vulkan without hitting Xvnc
  GLX/EGL vsync errors. Every shell command, Python script, or notebook the agent runs still
  has full access to your NVIDIA GPU.
- **Let the container be your sandbox:** Because the desktop already runs inside rootless
  Podman with no general `sudo` and an isolated home volume, Antigravity's inner terminal
  sandbox may not be available in nested user namespaces. Use **Settings** (global or per
  project) to tune command approval policies (`request-review`, allowlists, or
  `always-proceed`) to match your comfort level inside the container.
- **Use `@` mentions and slash commands for ML work:**
  - Type `@` in the chat canvas to attach training scripts, `pyproject.toml`, config
    directories, or active terminal output directly to your prompt.
  - Use `/plan` before large training-pipeline refactors, `/compact` when a long debugging
    session fills context, and `/schedule` if you want the agent to periodically check a
    long training run's logs.
  - Add reusable project instructions in `.agents/skills/` or `AGENTS.md` inside your
    repository (for example, reminding the agent which dataset paths, `uv` venv, or
    `d_gpu` setup your project expects).
- **Avoid breaking NGC's Python stack:** Remind the agent (or add a rule in `AGENTS.md`)
  to use `uv pip install` or a `--system-site-packages` venv under `$HOME` without
  unsetting `PIP_CONSTRAINT` / `UV_CONSTRAINT`, so automated dependency installs never
  downgrade NGC's CUDA PyTorch or JAX.
- **Keep Chrome available for web/docs tasks:** Chrome is pre-wrapped with `--no-sandbox`
  and works inside the VNC session for viewing JupyterLab, TensorBoard, Netron, and
  signing in to Antigravity.

### Keeping Antigravity up to date

| Component | How to update |
|-----------|---------------|
| **Antigravity App** (`/opt/Antigravity`) | Run `d_distro=<distro> d_target=gnome-agy d_pull` (GHCR) or `d_build_fresh` (local build), then `d_run`. The app's in-app updater cannot write to `/opt`. |
| **Antigravity CLI** (`~/.local/bin/agy`) | Self-updates automatically inside your persistent home volume. |
| **Python SDK** (`/opt/venv`) | Run `uv pip install -U google-antigravity` inside the container (run `d_commit` from the host to persist it across `d_run`, or rebuild). |

### Optional: Official NVIDIA Agent Skills (`NVIDIA/skills`)

If you use a coding agent *inside* an NGC container (Antigravity, Claude Code, Codex,
OpenCode, or Cursor) for CUDA, cuDNN, JAX, or PyTorch work, NVIDIA publishes portable
agent skills at [NVIDIA/skills](https://github.com/NVIDIA/skills).

Useful skills for these NGC images include:
- **`nvcdl`:** `cudnn-compile-and-serialize`, `cuda-python`,
  `compute-sanitizer-diagnose-cuda-bugs`, `nsight-port-cpu-to-gpu`,
  `cute-dsl-deprecation-migration`
- **`nvpt` / `nvjax`:** `compute-sanitizer-diagnose-cuda-bugs`,
  `nsight-port-cpu-to-gpu`, `cuequivariance-torch` / `cuequivariance-jax`

To install skills into your persistent `$HOME` or project repo from inside the container,
first install `npm` (the NGC images include `nodejs` but omit `npm` by default), then use the `skills` CLI:

```bash
# Inside the container (commit from host if you want npm to persist across rebuilds):
vnc-pkg install npm

# Install the interactive skill finder, or add specific skills for your agent:
npx skills add nvidia/skills --skill nvidia-skill-finder --yes
```

> **NGC caveat:** Skip generic library-installer skills (such as `cudnn-install`) that
> tell an agent to pip-install `nvidia-cudnn-cu12`/`cu13` or replace PyTorch/JAX. On
> `nvcdl`, NGC already ships `libcudnn`; on `nvpt` and `nvjax`, keep
> `/etc/pip/constraint.txt` (`PIP_CONSTRAINT` / `UV_CONSTRAINT`) intact.

---

## 10. Security and Remote Access Reminders

- **Untrusted networks:** VNC traffic is unencrypted. Set `d_bind=127.0.0.1` in `.env` so
  VNC, noVNC, and container SSH bind only to host loopback, and tunnel them over the
  **host's** SSH:
  ```bash
  ssh -L 6381:127.0.0.1:6381 -L 7201:127.0.0.1:7201 user@gpu-host
  ```
- **Trusted browser HTTPS for noVNC:** Each instance generates a self-signed certificate
  by default. To eliminate browser warnings on a LAN, configure `d_novnc_cert` and
  `d_novnc_key` with `mkcert` (see [Trusted noVNC certificate](README.md#trusted-novnc-certificate-mkcert)).
- **No screen locking:** Screen locking is intentionally disabled because the container
  user has no password to unlock it. Do not install screen-locker packages.
- **Secrets hygiene:** Keep `VNC_PASSWORD` in `.env` (mode `600`) on the host; never pass
  it via `-e` into container environment variables. To shut down a GNOME Flashback desktop
  cleanly, use **Applications → System Tools → Log Out (stop the container)** or
  `podman stop <instance>` from the host.

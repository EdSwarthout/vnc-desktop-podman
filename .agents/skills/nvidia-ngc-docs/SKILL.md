---
name: nvidia-ngc-docs
description: >-
  Write user-facing documentation, tutorials, articles, and usage examples
  combining NVIDIA NGC containers (PyTorch, JAX, CUDA-DL) with
  EdSwarthout/vnc-desktop-podman. Use only when authoring guides or translating
  NVIDIA NGC documentation into vnc-desktop-podman workflows; for changing
  container/nvidia/, Containerfiles, env.rc, or GPU CDI setup, use the
  nvidia-ngc skill instead.
---

# NVIDIA NGC Desktop Documentation & Content Skill

Use this skill when authoring **user-facing documentation, tutorials, articles, or workflow examples** that combine **NVIDIA Optimized Frameworks (NGC)** with **vnc-desktop-podman**.

> For modifying `container/nvidia/Containerfile`, `container/nvidia/env.rc`, Python constraints, tests, or host GPU/CDI configuration, load `.agents/skills/nvidia-ngc/SKILL.md` instead.

## 1. Architecture & Layering Model

Describe the repo's three-layer build on top of NVIDIA's Ubuntu 24.04 NGC images (`amd64` and `arm64`):

1. **Layer 1 — `browser` (`container/nvidia/Containerfile`)**:
   - Shared `nvidia` stage on the NGC image: Dropbear SSH (container port `2222`, key-only), TigerVNC/noVNC, Google Chrome, user-writable `/opt/uv` (`uv`), nested rootless Podman (4.9 / CNI + pasta), and `vnc-pkg`. The self-updating CLI installers (`install_agy`, `install_claude`, `install_opencode`, `install_codex`, `install_grok`, `install_t3code`, `install_*_desktop`) are overlaid onto the final image by `container/cli-installers/`.
   - Distro stage (`nvpt`, `nvjax`, or `nvcdl`) adds framework/JupyterLab packages and tags `vnc-desktop-<distro>:browser-2611` (no separate `base` or `vnc` targets for NGC distros):
     - `d_distro=nvpt` (`nvcr.io/nvidia/pytorch:26.11-py3`): PyTorch (with NGC's JupyterLab) plus `ffmpeg`, source-built `torchaudio`, `torchcodec`, Hugging Face (`transformers`, `datasets`, `diffusers`, `accelerate`, `sentence-transformers`), Keras 3 (`KERAS_BACKEND=torch`), `visualkeras`, `netron`, `librosa`, and `openai[aiohttp]`; pins NGC's torch stack and `numpy` in `/etc/pip/constraint.txt`.
     - `d_distro=nvjax` (`nvcr.io/nvidia/jax:26.11-py3`): JAX plus JupyterLab/`jupytext`/`pytest`/`matplotlib` dev tools; pins NGC's `jax`, `jaxlib`, `jax-cuda*`, and `numpy` in `/etc/pip/constraint.txt`.
     - `d_distro=nvcdl` (`nvcr.io/nvidia/cuda-dl-base:26.11-cuda13.5-devel-ubuntu24.04`): CUDA 13.5 `devel` (`CUDA_HOME=/usr/local/cuda`), cuDNN, NCCL, TensorRT, plus `cupy-cuda13x`, `nvidia-cudnn-frontend`, and JupyterLab/`jupytext` (no PyTorch/JAX; no `/etc/pip/constraint.txt`).
2. **Layer 2 — X11 Desktop** (on `browser`):
   - `d_target=lxqt` or `d_target=gnome` (GNOME Flashback).
3. **Layer 3 — Agent Desktop** (on Layer 2 desktop):
   - `d_target=lxqt-antigravity` or `d_target=gnome-antigravity` (short aliases `lxqt-agy`, `gnome-agy`), adding the Google Antigravity desktop App (`/usr/local/bin/antigravity` wrapper with `--no-sandbox --password-store=basic` and conditional `--use-angle=swiftshader`) and Python SDK (`google-antigravity`) in `/opt/venv` (`--system-site-packages`, plus `-c /etc/pip/constraint.txt` on `nvpt`/`nvjax` so NGC's GPU stack stays importable). The Antigravity CLI (`agy`) is installed per home with `install_agy`; the standalone Antigravity IDE is not included.

## 2. Standard User Commands & Workflow Rules

Always use `env.rc`'s `d_*` helpers and match the repo's persistence and security model:

- **One-time setup (`.env` & helpers)**:
  ```bash
  printf 'export VNC_PASSWORD=yourpass\n' > .env && chmod 600 .env
  source env.rc
  ```
  - `.env` stays on the host (gitignored, mode `600`). `VNC_PASSWORD` never enters the container environment: on a fresh home, `d_run` writes `$d_home/.config/tigervnc/passwd.init` (mode `600`), which `start.sh` converts to `passwd` and deletes on first boot.
- **Pulling prebuilt multi-arch GHCR images (`gnome-antigravity` for `nvpt`, `nvjax`, `nvcdl`)**:
  ```bash
  d_distro=nvpt d_target=gnome-antigravity d_pull
  ```
  - Note: GHCR images use container user `ed` (`1001:1001`). On hosts with a different UID/GID (such as `1000:1000` on default Ubuntu or DGX Spark), document either setting `d_user=ed` and preserving the default flags in `d_run_opts=("-d" "--cap-add=NET_RAW" "--userns=keep-id:uid=1001,gid=1001")` in `.env`, or building locally with `d_build` (see `docs/README.md`).
- **Building locally**:
  ```bash
  mkdir -p "$d_dir/apt-cache-ubuntu/archives"   # NGC distros share the ubuntu apt cache
  d_distro=nvpt d_target=gnome-antigravity d_build
  ```
- **Running & connecting**:
  ```bash
  d_select 1
  d_distro=nvpt d_target=gnome-antigravity d_run
  d_distro=nvpt d_target=gnome-antigravity d_novnc
  ```
  - Remember to pass `d_distro` and `d_target` on every command (or export/set them in your shell or `.env`), because `d_select N` only chooses the instance number.
  - `d_run` automatically adds `--shm-size=8g` (`d_nvidia_shm_size`), `--ulimit memlock=-1 --ulimit stack=67108864`, and `--device nvidia.com/gpu=all` when `d_gpu=auto` detects an NVIDIA CDI spec. On hosts with `nvidia-container-toolkit` 1.20 (amd64 and arm64 DGX Spark), note the two `/etc/nvidia-container-toolkit/nvidia-cdi-refresh.env` settings (`NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification` for nested podman and `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes` for podman 4.9 / DGX Spark) and removing stale `/etc/cdi/nvidia.{yaml,json}` (refer readers to `docs/README.md`).
  - Host ports: plain desktops use `nvpt` `7600+N` (noVNC `6780+N`), `nvjax` `7650+N` (`6830+N`), `nvcdl` `7700+N` (`6730+N`); `*-antigravity` uses the agent ports `7200+N` (`6380+N`) across all distros, so running multiple `*-antigravity` instances simultaneously requires different instance numbers `N` (or `d_run_new`).
  - Optional SSH (key-only, host port `VNC_PORT + 1000`): run `d_distro=... d_target=... d_ssh=1 d_run`, then `d_distro=... d_target=... d_ssh_enroll` and `d_distro=... d_target=... d_ssh`. Useful for terminal access, `scp`/SFTP, and port-forwarding JupyterLab (`d_ssh -L 8888:127.0.0.1:8888`).
- **Persistence, Python environments & networking**:
  - Per-instance home directories are bind-mounted on the host (`~/.bashrc`, SSH keys, browser profiles, and user-created `uv` venvs inside `$HOME` survive rebuilds). Use `uv venv --system-site-packages ~/venvs/myproj` for persistent project venvs that still see NGC's GPU stack. In `*-antigravity` images, the pre-installed `/opt/venv` lives in the image layer, so packages added to `/opt/venv` require `d_commit` or a rebuild to persist.
  - Both `PIP_CONSTRAINT` and `UV_CONSTRAINT` point to `/etc/pip/constraint.txt` in `nvpt`/`nvjax` so `pip`/`uv` don't overwrite NGC's GPU stack (override with `PIP_CONSTRAINT= UV_CONSTRAINT=` only when intentionally replacing the stack in an isolated venv).
  - Use `d_user_files=1` (or a path) / `d_build_user_files` to seed dotfiles into new homes on pulled or built images without rebuilding.
  - Inside the container, install repo packages via `vnc-pkg install <pkg>` (no general `sudo`) and snapshot from the host with `d_commit`.
  - On untrusted networks, set `d_bind=127.0.0.1` and tunnel VNC/noVNC over the **host's** SSH (`d_ssh=1` also obeys `d_bind`).

## 3. Antigravity Agent Tips to Include
When documenting `*-antigravity` NGC desktops, highlight practical tips for working with Antigravity inside a rootless GPU container:
- **Three surfaces, one workspace**:
  - **Antigravity App** (`antigravity` or **Applications → Development → Antigravity**, or from the host via `d_exec -s -d antigravity`): GUI command center for parallel conversations, `@` mentions (files, folders, terminals, rules, MCP), slash commands, media/plot uploads, and scheduled tasks. The Electron UI runs with `--use-angle=swiftshader` over Xvnc, while Python/CUDA jobs it launches use the NVIDIA GPU normally.
  - **Antigravity CLI (`agy`)**: run `install_agy` once per home to install into `~/.local/bin/agy` (persists across rebuilds and self-updates). Ideal for fast terminal sessions over `d_ssh` or inside `tmux` while monitoring GPU jobs (`nvidia-smi`).
  - **Antigravity Python SDK (`google-antigravity`)**: pre-installed in `/opt/venv` (first on `PATH`, created with `--system-site-packages`) so a single script can import `google.antigravity` right alongside `torch`, `jax`, or `cupy` (`GEMINI_API_KEY` or Vertex AI).
- **Sign-in & config persistence**: App sign-in opens the container's Chrome and stores credentials via `--password-store=basic` under `~/.config` (persists on the host-mounted home). CLI settings live in `~/.gemini/antigravity-cli/settings.json`.
- **Container-as-sandbox**: the container already isolates the host (rootless podman, no general `sudo`, separate home volume). Inside rootless containers, Antigravity's inner terminal sandbox may not be available — rely on the container boundary and configure project/global approval policies in Settings as needed.
- **Updating each piece**: App via `d_pull` (GHCR) or `d_build_fresh` (its built-in updater cannot write `/opt`); CLI updates itself in `~/.local/bin`; SDK via `uv pip install -U google-antigravity` (ephemeral until `d_commit` or rebuild).

## 4. Content & Tutorial Authoring Guidelines

1. **Translate NVIDIA NGC documentation to `env.rc` workflows**:
   - Map `docker run --gpus all --ipc=host --ulimit memlock=-1 --ulimit stack=67108864 ...` examples from the *Containers For Deep Learning Frameworks User Guide* directly to `d_distro=<nvpt|nvjax|nvcdl>` + `d_run` (noting that `d_run` handles CDI GPU passthrough, `8g` `/dev/shm`, and memlock/stack ulimits automatically).
   - Reference the *Frameworks Support Matrix* when citing CUDA, cuDNN, NCCL, or Python versions for a given NGC release tag (check `container/nvidia/env.rc` for the repo's current tag, currently `26.11-py3` / `26.11-cuda13.5-devel-ubuntu24.04`).
2. **Respect repository safety & testing invariants in examples**:
   - Never suggest installing screen-locking packages or daemons (containers run passwordless users; verified by `tests/lock.sh`).
   - Never suggest general `sudo` or passing `VNC_PASSWORD` in container environment variables.
   - Reference `d_test` (which runs `tests/nvidia.sh`) and `d_screenshots` for verification, and note that nested containers have no GPU (`/dev/nvidiactl` absent), so GPU/CUDA checks must be verified on a GPU host.
3. **Highlight each distro's actual role in this repo**:
   - **PyTorch (`nvpt`)**: Ready-to-run GPU training/inference desktop with NGC PyTorch, `torchaudio`/`torchcodec`, Hugging Face, Keras 3 (`torch` backend), and JupyterLab.
   - **JAX (`nvjax`)**: GPU-accelerated XLA/JAX desktop with JupyterLab, `jupytext`, `pytest`, and `matplotlib`.
   - **CUDA-DL (`nvcdl`)**: Framework-free CUDA 13.5 `devel` desktop (cuDNN, NCCL, TensorRT, `nvcc`, `cupy-cuda13x`, `nvidia-cudnn-frontend`, JupyterLab) for custom CUDA/C++ builds or installing your own ML stack.

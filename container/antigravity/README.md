# Google Antigravity agent desktop (`d_target=lxqt-antigravity`, `gnome-antigravity`)

[Google Antigravity](https://antigravity.google), Google's agentic coding platform: the
desktop App, its Python SDK, and an installer for its CLI (`agy`), on LXQt (with
Google Chrome, TigerVNC/noVNC, nested podman and the CLI installers). The
[`Containerfile`](Containerfile) here builds the same App binary across Ubuntu, Fedora,
`nvpt` (NVIDIA NGC PyTorch), `nvjax` (NVIDIA NGC JAX), and `nvcdl` (NVIDIA NGC CUDA-DL),
on top of `vnc-desktop-<distro>:<desktop>-<version>` (`lxqt`, plus `gnome` on Ubuntu and
the NGC distros) and tagged `vnc-desktop-<distro>:<desktop>-antigravity-<version>`. On
NGC distros (`nvpt`, `nvjax`, `nvcdl`), `/opt/venv` is created with
`--system-site-packages` (and `-c /etc/pip/constraint.txt` where present) so NGC's
CUDA/PyTorch/JAX/CuPy stacks remain importable from `python3` alongside the SDK. It builds
on amd64 and arm64: Google publishes the App, the CLI and the SDK's wheels for both, and
it runs on an arm64 DGX Spark as well as on amd64.

![The Antigravity App in an instance on arm64, and in a nested instance inside it](../../docs/antigravity/lxqt-nested.png)

```bash
source ./env.rc
d_target=lxqt-agy d_build                  # builds vnc-desktop-ubuntu:lxqt-2604 first (lxqt-antigravity also works)
d_select 1; d_target=lxqt-agy d_run        # u26-lxqt-agy-7201
d_target=lxqt-agy d_vnc                    # VNC 7201 (needs vncviewer)
d_target=lxqt-agy d_novnc                  # or noVNC on 6381, in a browser
d_distro=fedora d_target=lxqt-agy d_run    # Fedora's: f45-lxqt-agy-7201, same ports
d_distro=nvpt d_target=gnome-agy d_build   # NVIDIA PyTorch + GNOME + Antigravity (GPU): nvpt2611-gnome-agy-7201
d_distro=nvjax d_target=gnome-agy d_build  # NVIDIA JAX + GNOME + Antigravity (GPU): nvjax2611-gnome-agy-7201
d_distro=nvcdl d_target=gnome-agy d_build  # NVIDIA CUDA-DL + GNOME + Antigravity (GPU): nvcdl2611-gnome-agy-7201
```

On Ubuntu and the NVIDIA NGC distros it also comes on GNOME Flashback:
`d_target=gnome-antigravity` (or `gnome-agy`, built on `vnc-desktop-<distro>:gnome-<version>`,
instances `u26-gnome-agy-<VNC port>`, `nvpt2611-gnome-agy-<VNC port>`, etc.). Multi-arch
prebuilt images of `gnome-antigravity` for Ubuntu and the NVIDIA NGC distros (`nvpt`,
`nvjax`, `nvcdl`) are published to GHCR (`d_target=gnome-antigravity d_pull`, or with
`d_distro=nvpt|nvjax|nvcdl`; see
[Prebuilt images (GHCR)](../../docs/README.md#prebuilt-images-ghcr)).
It has the same ports as `lxqt-antigravity`, so run the two on different numbers.

Keep `d_target=lxqt-agy` (or `lxqt-antigravity` / `gnome-agy` / `gnome-antigravity`) on
each line (or set it in your shell or `.env`): the instance's name, home and ports follow it.

| Distro | Target | Container name and home under `$d_dir` | VNC | noVNC |
|--------|--------|----------------------------------------|-----|-------|
| ubuntu | `lxqt-antigravity`, `gnome-antigravity` | `u26-<desktop>-agy-<VNC port>` | 7200+N | 6380+N |
| fedora | `lxqt-antigravity` | `f45-lxqt-agy-<VNC port>` | 7200+N | 6380+N |
| nvpt   | `lxqt-antigravity`, `gnome-antigravity` | `nvpt2611-<desktop>-agy-<VNC port>` | 7200+N | 6380+N |
| nvjax  | `lxqt-antigravity`, `gnome-antigravity` | `nvjax2611-<desktop>-agy-<VNC port>` | 7200+N | 6380+N |
| nvcdl  | `lxqt-antigravity`, `gnome-antigravity` | `nvcdl2611-<desktop>-agy-<VNC port>` | 7200+N | 6380+N |

Nested (from inside an instance) it prefixes the parent's VNC port: `<parent port>-<that name>`.

## What's in it

- **Antigravity App** (the agent "command center"): in the menu under Development, or
  run `antigravity`. It is an Electron app from Google's Linux tarball, unpacked in
  `/opt/Antigravity`. `/usr/local/bin/antigravity` is a wrapper that adds:
  - `--no-sandbox`: Chromium's sandbox needs user namespaces or a setuid helper, and
    neither works in a rootless container (the same as Chrome's wrapper).
  - `--password-store=basic`: secrets such as the Google sign-in are stored in a file
    under `~/.config`, not a keyring (LXQt has no keyring daemon, and the container user
    has no password to unlock one on GNOME either).
  - `--use-angle=swiftshader`: keeps GPU/WebGL compositing via Electron's bundled
    SwiftShader Vulkan ICD without Xvnc GLX/EGL vsync errors (skipped when overridden or
    on GPU-backed Wayland).

  Sign-in opens Google Chrome in the instance. On `gnome-antigravity`, Chrome's first launch
  in a new home shows GNOME's **"Choose password for new keyring"** prompt: set a password
  to encrypt Chrome's saved passwords and cookies on disk, or leave it blank to avoid
  unlock prompts (see [Inside the container](../../docs/README.md#inside-the-container)).
- **`install_cli_agy`**: installs the Antigravity CLI with Google's installer
  (`https://antigravity.google/cli/install.sh`) into `~/.local/bin/agy`, on the home
  volume, where it updates itself, like `install_cli_claude`. Run it once per home, as
  the user. Arguments go to the installer (`--dir PATH`).
- **Python SDK** ([antigravity-sdk-python](https://github.com/google-antigravity/antigravity-sdk-python)):
  `google-antigravity` from PyPI, whose wheels carry the compiled runtime the SDK runs
  (cloning the repository isn't enough). It is in a virtual environment, `/opt/venv`,
  first on the PATH, so `python3` finds it:
  ```bash
  export GEMINI_API_KEY=…     # or Vertex AI: see the SDK's README
  python3 -c 'from google.antigravity import Agent, LocalAgentConfig'
  ```
  Examples are in the repository's `examples/`, and a skill for coding agents in
  `skills/google-antigravity-sdk` (not part of the wheel: copy it to
  `~/.claude/skills` or `~/.agents/skills` if you want it). The venv and `uv` (`/opt/uv/bin`) belong to
  the user, so `uv pip install -U google-antigravity` or other packages need no root;
  they are lost when the instance is replaced (the venv is in the image, not the home).

## Updating

- **App**: the image has the newest release at build time. Its own updater can't
  write to `/opt`: rebuild with `d_target=lxqt-antigravity d_build_fresh` (or
  `gnome-antigravity`).
  To pin a version: `d_target=lxqt-antigravity d_build --build-arg
  ANTIGRAVITY_VERSION=2.34.0` (a version from
  `https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/releases`),
  or `--build-arg ANTIGRAVITY_TGZ=<url>` for a given tarball.
- **CLI**: updates itself in `~/.local/bin`.
- **SDK**: `uv pip install -U google-antigravity` for this instance, or rebuild;
  `--build-arg ANTIGRAVITY_SDK_VERSION=…` pins it.

## Starting it from a script

Launch the desktop app with the session's D-Bus and display environment:

```bash
d_target=lxqt-agy d_exec -s -d antigravity
```

The Antigravity IDE (the standalone VS Code-based editor) is not included.

# TODO

Research these items and create plans:

## Keyboard

- Hotkeys on desktop

## Stages/Homes

- Support a single host home for all:
  - Distro Desktops
  - Agent Desktops
  - Agent CLI installs (Should already be supported)


- Support a single Image for all:
  - Distro Desktops
  - Agent Desktops
  - Agent CLI installs (done)

- Host Dashboard
  - Run Time
	- VNC clients
    - NoVNC tabs
	- Container Management
	- Image Management

  - Build Time


## Podman -- Mix and match nested and nest home

- Podman Images
  - Image pull from Container


- podman desktop

- Nested support
  - Create Container from nested container image
  - Create container from nested container home (nested container


## Network

- private network

- openshell network

## Python / uv

- Default `uv pip install` environment for `base`, `browser`, and plain `desktops` images
  (currently only `antigravity` and `grok` create a user-owned `/opt/venv` with
  `ENV VIRTUAL_ENV=/opt/venv`; other images ship `/opt/uv/bin/uv` with no active venv, so
  `uv pip install` fails with `No virtual environment found`):
  - Option 1: Seed a user-owned `/opt/venv` + `ENV VIRTUAL_ENV=/opt/venv` (and `PATH`) in
    every distro's `base` stage (matches `antigravity`/`grok`; non-persistent across
    `d_run --replace` unless `d_commit`; consider `UV_LINK_MODE=copy` to avoid cross-fs
    hardlink warnings between `~/.cache/uv` and `/opt/venv`).
  - Option 2: Bootstrap a persistent venv in `$HOME` (e.g. `~/.venv`), surviving rebuilds
    and `d_run` with same-fs hardlinks, while handling Python/glibc version differences
    across shared homes (e.g. Ubuntu 26.04 vs. NGC Ubuntu 24.04).
  - Note: NGC image builds (`container/nvidia/Containerfile`: `nvpt`, `nvjax`, `nvcdl`)
    run build-time `pip install` as `USER root` into the system Python
    (`/usr/local/lib/python*/dist-packages`) with `/etc/pip/constraint.txt`, whereas the
    runtime container user has no root; any default venv on NGC must use
    `--system-site-packages` and keep `UV_CONSTRAINT=/etc/pip/constraint.txt` so NGC's
    pinned CUDA/PyTorch/JAX stack stays visible and unshadowed.

---
name: nvidia-ngc
description: >-
  The NVIDIA NGC distro family of vnc-desktop-podman (container/nvidia/: nvpt PyTorch,
  nvjax JAX, nvcdl CUDA-DL): stages nvidia + <distro> on an NGC image (Ubuntu 24.04),
  container/nvidia/env.rc tables and wrappers, adding an NGC base or release, Python
  packages on NGC's pinned torch/jax stacks, the GPU through CDI (d_gpu) and its host
  setup on amd64 and the arm64 DGX Spark, nested podman 4.9 limits and shellcheck 0.9.0.
  Use when changing anything under container/nvidia/ or the GPU/CDI setup.
---

# NVIDIA NGC distros

One distro per NGC image, each building `browser` in `container/nvidia/Containerfile` and
layering desktops (`lxqt`, `gnome` Flashback) and agent desktops (`lxqt-antigravity`,
`gnome-antigravity`) on top via `env.rc`'s standard Layer 2 / Layer 3 resolution. Today:
- `nvpt` (`nvcr.io/nvidia/pytorch:26.11-py3`), images `vnc-desktop-nvpt:<target>-2611`,
  instance `nvpt2611-<desktop>-<7600+N>`, noVNC `6780+N`, SSH `8600+N`.
- `nvjax` (`nvcr.io/nvidia/jax:26.11-py3`), images `vnc-desktop-nvjax:<target>-2611`,
  instance `nvjax2611-<desktop>-<7650+N>`, noVNC `6830+N`, SSH `8650+N`.
- `nvcdl` (`nvcr.io/nvidia/cuda-dl-base:26.11-cuda13.5-devel-ubuntu24.04`), images
  `vnc-desktop-nvcdl:<target>-2611`, instance `nvcdl2611-<desktop>-<7700+N>`, noVNC
  `6730+N`, SSH `8700+N`.
NGC bases only (no vllm). Dropbear SSH (`d_ssh=1`) is enabled; multi-arch
`gnome-antigravity` images are published to GHCR by
`.github/workflows/release-nvidia-images.yml` (`d_pull`). The layer
follows `self-contained-layer`.

## Layout
- `container/nvidia/Containerfile`: stage `nvidia` (`FROM ${BASE}`, any NGC image) is the
  complete common `browser` base (no desktop): apt cache config, `apt-get upgrade`, full
  shared development tools, Dropbear SSH (`../sshd`, `CMD ["/usr/local/bin/sshd-start.sh"]`),
  TigerVNC/noVNC (`xterm` session), Chrome, CLI installers, user-writable `/opt/uv/bin`
  (`uv` + `/etc/skel/.config/uv/uv-receipt.json`), nested rootless podman, `vnc-pkg`, and
  UID/GID 1000-safe user creation. Then `FROM nvidia AS <distro>`, one stage per distro
  (`nvpt`, `nvjax`, `nvcdl`), tagged `vnc-desktop-<distro>:browser-<ver>`. Desktops
  (`container/lxqt/` `lxqt-ubuntu24`, `container/gnome/` `ubuntu`) and agent desktops
  (`container/antigravity/` `app-ngc`) layer on top without rebuilding the ML stack.
- `container/nvidia/env.rc` (sourced last by the top-level `env.rc`, after `.env`):
  - `d_nvidia_distros` (guarded append), `d_ssh_distros` (guarded append of all NVIDIA
    distros), and a `${…:-}`-guarded table block per distro (`nvpt`, `nvjax`, `nvcdl`):
    `d_bases`, `d_versions`, `d_images`, `d_dirs` (=nvidia), `d_aptcache_names` (=ubuntu),
    `d_short_distros` (key + version, e.g. `nvpt2611`), `d_desc_distros`,
    `d_descs[<key>:{browser,lxqt,gnome}]`, `d_targets_<key>=(browser lxqt gnome
    lxqt-antigravity gnome-antigravity)`, ports.
  - `eval` wrappers (each guarded against double wrapping): `_d_distro` (intercepts only
    `browser` so desktops and `<desktop>-<agent>` targets use `env.rc`'s standard Layer 2
    / Layer 3 resolution), `_d_run_args` (`--shm-size=$d_nvidia_shm_size`, 8g;
    memlock/stack ulimits; GPU per `d_gpu`), `d_run` (names the host's render GID, below).
- Apt cache: named after the image's os-release ID, so every NGC distro uses the
  `ubuntu` distro's (`d_aptcache_names[<key>]=ubuntu`; Ubuntu's single pool keeps 24.04
  and 26.04 .debs apart by file name). `d_build` passes the name as `DISTRO` to any
  Containerfile that declares `ARG DISTRO` (deb, nvidia).

## Adding another NGC base
1. Add `<key>` to `d_nvidia_distros` (the loop below registers it in `d_ssh_distros` too)
   and add a table block in `container/nvidia/env.rc` like `nvpt`'s
   (`d_aptcache_names[<key>]=ubuntu`: no new cache directory), picking an unused VNC /
   noVNC port range clear of existing ranges and SSH's +1000 ports (see the port table in
   `runtime-and-env`).
2. Add a `FROM nvidia AS <key>` stage in `container/nvidia/Containerfile` (`USER root` …
   `USER ${USERID}`), plus stage aliases in `container/lxqt/Containerfile` (from
   `lxqt-ubuntu24`), `container/gnome/Containerfile` (from `ubuntu`), and
   `container/antigravity/Containerfile` (from `app-ngc`).
3. `tests/test_env.sh` has a synthetic distro (`nvfake`) built from tables only: add
   build/run/port assertions for the real distro alongside `nvpt`/`nvjax`/`nvcdl`, and
   add it to `.github/workflows/release-nvidia-images.yml` if publishing to GHCR. Docs:
   `docs/README.md` NVIDIA section, `AGENTS.md` bullet, the port table in
   `runtime-and-env`, `README.md`, and this skill.

## New NGC release
Change `d_bases[<key>]` and `d_versions[<key>]` together. The short distro carries the
release (like `u26`), so it means new instance names and homes, not an upgrade in place.
The apt cache stays `ubuntu`'s, also when NGC moves to a newer Ubuntu.

## Python packages on NGC
- NGC's `PIP_CONSTRAINT` file (`/etc/pip/constraint.txt`) is empty by default: pip and uv
  will happily replace NGC's torch/jax. Write the image's own pins (`nvpt`: `numpy torch
  torchaudio torchcodec torchvision triton`; `nvjax`: `jax jaxlib jax-cuda* numpy`) into
  `/etc/pip/constraint.txt`, export both `PIP_CONSTRAINT=/etc/pip/constraint.txt` and
  `UV_CONSTRAINT=/etc/pip/constraint.txt`, assert the count, `diff` after install so a
  changed pin fails the build, and **keep `/etc/pip/constraint.txt` in the image** so
  runtime `pip install --user` and `uv pip install` are protected too (override with
  `PIP_CONSTRAINT= UV_CONSTRAINT=` when intentionally using another stack).
- Agent desktops with `/opt/venv` (e.g. `container/antigravity/Containerfile`'s `app-ngc`
  stage) MUST create `/opt/venv` with `--system-site-packages` and pass `-c
  /etc/pip/constraint.txt` so NGC's GPU stack stays visible from `python3`.
- torchaudio isn't in NGC's image and NGC's torch isn't on PyPI: build torchaudio from its
  git tag (`USE_CUDA=1 --no-build-isolation --no-deps`); torchcodec from PyPI `--no-deps`.
- `--upgrade` for "the latest" (without it pip keeps NGC's copies). `KERAS_BACKEND=torch`
  (no TensorFlow). Say which `pip check` conflicts the build accepts: NGC's torchtitan
  declares `datasets<4.8`, the latest transformers needs a newer one (user's choice).
- End each install `RUN` with an import check. GPU-less build noise (torchao's
  `mslk.so`) is harmless.

## Ubuntu 24.04 limits
- podman 4.9, nested on **CNI** with pasta: stays so until the NGC base moves to 26.04
  (podman 5). Don't propose netavark before then; `TODO.md` has the experiment's notes.
  While `netavark` is absent, `container/nvidia/Containerfile` writes
  `/etc/containers/storage.conf` setting
  `rootless_storage_path = "$HOME/.local/share/containers/storage-cni"` (checked in
  `tests/nvidia.sh`) so a sequential shared home (`d_home_name` / `d_home_dir`) never
  collides with Podman 5's `defaultNetworkBackend = netavark` in
  `~/.local/share/containers/storage`. Nested images an NGC home pulled before this switch
  stay in `storage/` but aren't listed; the file replaces the packaged defaults (Ubuntu
  24.04 keeps them in `/usr/share/containers/storage.conf`), so add any other setting there.
- Development tools are listed explicitly in stage `nvidia` (from `../deb`'s base list +
  `graphviz`; `apt-get` treats already-installed packages as no-ops); deliberately out:
  npm (hundreds of node-* packages; `vnc-pkg install npm`), gitg, freerdp3-x11 (not in
  24.04), btrfs-progs, iperf3. Dropbear SSH (`dropbear-bin`, `openssh-sftp-server`) and
  user-writable `/opt/uv/bin` (`uv`) are included.
- shellcheck is 0.9.0 in these images, newer elsewhere: code must pass both. Avoid
  `A && B || C` (SC2015; use one `[[ … && … ]]` or an `if`); 0.9's SC2317 is newer
  versions' SC2329; a directive covers only the next command.

## cuDNN on nvcdl
`import cudnn` only loads the `nvidia-cudnn-frontend` wheel. NGC's cuda-dl-base image
already ships `libcudnn`; do not pip-install `nvidia-cudnn-cu12` or `nvidia-cudnn-cu13`
over it. Build, release smoke, and `tests/nvidia.sh` require `cudnn.backend_version()`
to be non-zero and `libcudnn` to appear in `/proc/self/maps`. `cudnn.create_handle()`
runs only when `/dev/nvidiactl` is present (a GPU-less image build must not call it).

## GPU (CDI)
- `d_gpu`: `auto` adds `--device nvidia.com/gpu=all` when a spec in `/etc/cdi` or
  `/var/run/cdi` names it; `0`, `1`. `d_run_cmd` gets it too.
- Host setup (nvidia-container-toolkit 1.20, amd64 and the arm64 DGX Spark), in
  `/etc/nvidia-container-toolkit/nvidia-cdi-refresh.env`:
  - `NVIDIA_CTK_CDI_GENERATE_DISABLED_HOOKS=disable-device-node-modification`: drops the
    mount over `/proc/driver/nvidia/params`, without which nested containers fail
    (``crun: mount `proc` to `proc`: Operation not permitted``).
  - `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes`: without
    it the Spark's podman 4.9 fails with `unresolvable CDI devices nvidia.com/gpu=all`.
  - Remove stale `/etc/cdi/nvidia.{yaml,json}` (podman still reads them), restart
    `nvidia-cdi-refresh.service` (writes `/run/cdi/nvidia.yaml`), restart the instance,
    and `podman system migrate` in it if its podman ran (the pause process keeps the old
    mount namespace).
- A spec with additional GIDs puts the host's render GID in the user's groups: `d_run`
  names it `render` with `podman exec -u root` (host GID from `getent group render`;
  only the running host knows it, so no build arg). Only a name: rootless, it grants
  nothing.
- Nested instances get no GPU: GPU behaviour is only verified in a host instance. Say
  "untested on the GPU" rather than claiming it from a nested build.

## Lessons from the history
- Commit messages must not imply more than was verified: a CDI fix message implied
  netavark was reopened, and a later commit had to correct it.
- Cross-check host notes the user hands over against verified history (CDI notes once had
  each setting's comment on the other line), and ask when they disagree.
- Keep changes working on amd64 (RTX 4090) and arm64 (DGX Spark).
- Shell: don't nest heredocs with the same terminator in one command (the inner `EOF` ends
  the outer one and the rest runs as commands); write a script file instead.

## Checks
`bash tests/shellcheck.sh` (with 0.9.0 when possible), `bash tests/test_env.sh`,
`bash tests/doc_paths.sh`. `d_test` runs `tests/nvidia.sh` inside NGC instances (checking
`/dev/shm`, `/opt/uv`, `/etc/pip/constraint.txt`, framework imports, agent SDK + NGC
visibility, and GPU/CUDA when `/dev/nvidiactl` is present). Real build:
`d_distro=nvpt d_target=lxqt-agy d_build`, `d_distro=nvjax d_target=lxqt-agy d_build`, and
`d_distro=nvcdl d_target=lxqt-agy d_build` (nested works, no GPU), then `d_run` / `d_test`
on the host for CUDA.

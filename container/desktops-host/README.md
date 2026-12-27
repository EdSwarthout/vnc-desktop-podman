# Host-Mounted Multi-Desktop Layer (`container/desktops-host/`)

Self-contained Layer 3 target (`d_target=desktops-host`) thinly layered on top of
[`container/desktops/`](../desktops/README.md) (**GNOME Flashback** + **LXQt**, X11). It
bind-mounts the host's `$HOME` and a configurable list of additional host directories into
the container while keeping the container desktop **completely independent** of the host
desktop.

## How desktop isolation works

- **Independent container `$HOME`:** The container's `/home/$USER` (`$HOME`) stays on its
  own isolated instance volume (`$d_home`, or a sequential shared home via `d_home_name`).
  GNOME Flashback (`dconf`, panels, themes), LXQt, Chrome profiles (`SingletonLock`),
  GNOME Keyring, `~/.bashrc`, Dropbear SSH keys, `$HOME` app installers (`~/.local/`), and
  nested rootless Podman storage (`~/.local/share/containers`) never read or touch host
  dotfiles.
- **Host `$HOME` at `/host/home`:** The host's `$HOME` is bind-mounted separately at
  `/host/home` (configurable via `d_host_home_mount`, always outside `/home/*`) and
  conveniently linked at `~/host-home` and bookmarked as **Host Home** in GTK / PCManFM-Qt
  file managers.
- **No `d_rm` or concurrency hazards:** `d_rm` only removes the container's isolated
  `$d_home`, never `/host/home` or extra host mounts. Multiple `desktops-host` instances
  can run concurrently without home-lock conflicts, and `d_run` refuses to run if
  `d_home_dir` points to the host's `$HOME`.

## Supported distros

| Distro | Stage | Parent image | Port base (VNC / noVNC) |
|---|---|---|---|
| `ubuntu` (26.04) | `ubuntu` | `vnc-desktop-ubuntu:desktops-2604` | `6900+N` / `6080+N` |
| `nvpt`, `nvjax`, `nvcdl` (NGC Ubuntu 24.04) | `nvpt`, `nvjax`, `nvcdl` | `vnc-desktop-<distro>:desktops-2611` | `7600+N`, `7650+N`, `7700+N` |

## Build and run

Build locally so the container user's `UID`/`GID` match your host user (with
`PODMAN_USERNS=keep-id`, files in `/host/home` and extra mounts have matching ownership):

```bash
source env.rc

# Build (reuses/builds desktops first; desktops-host adds only the thin entrypoint layer)
d_target=desktops-host d_build

# Run with host $HOME at /host/home (rw) plus extra host directories
d_select 1
d_host_mounts=(/data /srv/models:/models:ro)
d_target=desktops-host d_run

# Inspect mounts and ports before or after starting
d_target=desktops-host d_info

# Open desktop
d_target=desktops-host d_novnc   # or d_vnc
```

All `desktops`, SSH, pod, and NVIDIA NGC options work identically:

```bash
# Start directly in LXQt instead of GNOME Flashback (or switch live with vnc-switch-desktop)
d_target=desktops-host d_desktop=lxqt d_run

# Read-only host home + Dropbear SSH
d_target=desktops-host d_host_home_mode=ro d_ssh=1 d_run

# NVIDIA NGC PyTorch with GPU and host datasets
d_distro=nvpt d_target=desktops-host d_build
d_host_mounts=(/srv/datasets:/datasets:ro)
d_distro=nvpt d_target=desktops-host d_select 1
d_distro=nvpt d_target=desktops-host d_run
```

## Configuration variables (`.env` or per command)

| Variable | Default | Description |
|---|---|---|
| `d_host_home` | `1` | `1`: mount host `$HOME`; `0` or empty: disable; `/path`: mount an explicit host directory |
| `d_host_home_mount` | `/host/home` | Container mountpoint for host home (must be absolute and outside `/home/*` and reserved system paths) |
| `d_host_home_mode` | `rw` | Mount mode for host home: `rw` or `ro` |
| `d_host_mounts` | `()` | Bash array of extra host directory specs: `/path` (same path `rw`), `/path:ro`, `/src:/dst`, or `/src:/dst:ro\|rw` (leading `~/` expands to `$HOME/`) |

Example `.env` snippet:

```bash
d_target=desktops-host
d_host_home_mode=rw
d_host_mounts=(
    /data
    /srv/models:/models:ro
    /mnt/shared:/mnt/shared:rw
)
```

### Validation & safety rules

- Missing host paths in `d_host_home` or `d_host_mounts` fail fast before creating the
  container (Podman will not silently create missing directories on the host).
- Reserved container destinations (`/`, `/bin`, `/sbin`, `/lib*`, `/usr`, `/etc`, `/proc`,
  `/sys`, `/dev`, `/run`, `/tmp`, `/var/cache/apt-*`, `/home`, `/home/$d_user`, and
  `/home/$d_user/{.config,.local,.cache,.ssh}`) and duplicate destinations are refused.
- Mounts rely on `--security-opt label=disable` (never `:z`/`:Z` SELinux relabeling).
- `d_test` and `d_screenshots` automatically disable host-home and extra mounts so
  throwaway tests never expose your real `$HOME`.

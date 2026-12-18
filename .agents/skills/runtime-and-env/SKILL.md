---
name: runtime-and-env
description: >-
  Reference for vnc-desktop-podman runtime scripts (container/start.sh, vncserver-wrapper,
  nested-subids, vnc-pkg) and top-level env.rc (helpers, port and instance naming scheme,
  d_commit/d_commit_watch, VNC/noVNC TLS and password flow, nested podman, networking,
  d_bind, and pasta). Use when modifying env.rc, start.sh, vnc-pkg, nested-subids,
  vncserver-wrapper, ports, TLS/passwords, or tests/test_env.sh.
---

# Runtime Scripts and `env.rc` Reference

## 1. Top-level `env.rc` conventions
- Top-level helpers: `d_0`, `d_pull`, `d_build`, `d_build_fresh`, `d_select`, `d_info`, `d_run_new`,
  `d_run`, `d_run_cmd`, `d_vnc`, `d_novnc`, `d_logs`, `d_commit`, `d_commit_watch`,
  `d_uncommit`, `d_exec`, `d_rdp`, `d_all`, `d_screenshots`, `d_test`, `d_rm`.
- Build podman commands as bash arrays, `echo` then run; quote expansions; functions needing
  an instance call `_d_need_instance`.
- `d_dirs` maps `ubuntu`/`debian` → `deb/` and `devtools` → `chrome/`.
- Every built image is labeled `org.opencontainers.image.description` from `d_desc_distros`
  and `d_descs` (add new distros/targets there, or in `container/<name>/env.rc`).
- Sourced extensions at the end of `env.rc` (in order): `chrome/env.rc` (`d_chrome`,
  `d_chrome_mcp`, `d_devtools`), `container/sshd/env.rc` (`d_ssh`, `d_ssh_enroll`, plus
  `d_run` wrapper), `container/cli-installers/env.rc` (`d_build_cli_installers`,
  `d_cli_installers=1|0`, plus `d_pull` and top-level `d_build` wrappers; sourced before
  user-files so the order is target → cli-installers → user-files), `container/user-files/env.rc` (`d_build_user_files`, `d_user_files=1|PATH`,
  plus `d_pull` and top-level `d_build` wrappers), `container/nvidia/env.rc`,
  `container/grok/env.rc` (`gnome-grok` / `gnome-grk`), and `container/nested-mix/env.rc`
  (`d_img_list_in`, `d_img_pull_from`, `d_img_push_to`, `d_podman_remote`).
- Keep `bash tests/shellcheck.sh` (0 warnings), `bash tests/test_env.sh`, and
  `bash tests/doc_paths.sh` passing.

## 2. Port & instance naming scheme (N = 1..49)
- Instance name: `<short_distro>-<short_target>-<VNC port>`
  (`u26`, `d13`, `f45`, `arch`; agents abbreviated `agy`/`oc`/`cl`/`cx`/`grk`, e.g.
  `u26-lxqt-6901`, `u26-gnome-agy-7201`).
- Nested (`$container` set): prefixes the parent port chain from `$D_NAME` (e.g.
  `7201-u26-gnome-cl-7401`), switches `d_dir=/home/$d_user/Containers`, mounts
  `/var/cache/apt-<distro>`, omits `--hostname`.
- `d_target` accepts both long (`gnome-antigravity`) and abbreviated (`gnome-agy`,
  `lxqt-oc`, `gnome-cl`, `lxqt-cx`) forms; image tags always keep the full
  name (`vnc-desktop-ubuntu:gnome-antigravity-2604`).
- **VNC / noVNC port bases** (`<base>+N`):
  | Distro / layer | VNC | noVNC |
  |----------------|-----|-------|
  | `ubuntu` | 6900 | 6080 |
  | `debian` | 6950 | 6130 |
  | `devtools` | 7000 | 6180 |
  | `archlinux` | 7050 | 6230 |
  | *(reserved: omarchy)* | *7100* | *6280* |
  | `opencode` | 7150 | 6330 |
  | `antigravity` | 7200 | 6380 |
  | `fedora` | 7350 | 6530 |
  | `claude` | 7400 | 6580 |
  | `codex` | 7500 | 6630 |
  | `grok` | 7550 | 6680 |
  | `nvpt` | 7600 | 6780 |
  | `nvjax` | 7650 | 6830 |
  | `nvcdl` | 7700 | 6730 |
- **RDP** (`d_rdp_ports0`): `gnomewl` 7450+N → 3389, published by `d_run` only with `d_rdp=1`,
  on `d_bind`.
- **SSH** (every distro and stage, including NVIDIA NGC): `<VNC port> + d_ssh_offset` (1000, so 7900–8749) → 2222,
  published only with `d_ssh=1`, on `d_bind`.
- Same distro/layer shares ports across targets; `d_run_new`, `d_screenshots`, and `d_test`
  check `_d_port_used` (against `$_d_default_home`, not `$d_home`).
- **Shared & custom homes (`d_home_name`, `d_home_dir`)**: `d_home_name=<name>` sets
  `d_home=${_d_default_home%/*}/home-<name>`; `d_home_dir=<path>` sets `d_home` to an
  explicit path (taking precedence, e.g. a nested container's home). Sharing is **strictly
  sequential**: `d_run` (`_d_home_holder 1`) and `start.sh` (kernel `flock` on
  `~/.config/vnc-desktop/.home.lock`, fd 9 closed via `9>&-` in background children) refuse
  concurrent mounts across both top-level and nested containers. `d_rm` keeps shared/custom
  homes unless `--rm-home` is passed (and `_d_home_holder 0` finds no other container using
  it); `d_test` and `d_screenshots` clear `d_home_name`/`d_home_dir`.

## 3. Boot sequence (`container/sshd/sshd-start.sh`, `container/start.sh`, `vncserver-wrapper`, `nested-subids`)
- Every distro's `base` stage sets `CMD ["/usr/local/bin/sshd-start.sh"]`, which strips
  ambient caps, starts the background Dropbear restart loop, and `exec`s
  `/usr/local/bin/start.sh` (see `add-user-sshd` skill).
- `start.sh` runs under `--init` and `set -e` (keep every first-boot block idempotent):
  1. Strips ambient caps (`setpriv --inh-caps=-all --ambient-caps=-all`).
  2. Exports `$SHELL` from `/etc/passwd` (`podman` doesn't set it).
  3. First-boot home seeding: copies `/etc/skel`, adds guarded `~/.local/bin` to `PATH`,
     unpacks `/usr/local/share/user_files.tar`, adds `D_NAME` prompt.
  4. Runs `sudo /usr/local/sbin/nested-subids` (no args) to fit `/etc/subuid`/`/etc/subgid`
     and `newuidmap`/`newgidmap` file caps to the container.
  5. Converts and deletes `passwd.init`; starts `vncserver -fg` (or `vnc-wayland` when
     present) + `websockify` (HTTP + HTTPS; or `sleep infinity` for `base`).
- **VNC password flow**: never in container env. `d_run` writes mode-600 `passwd.init` when
  `passwd` is missing or when switching an existing home to a Wayland (`passwd.plain`) or
  `gnomewl` (`rdp-pass`) target (nested without `VNC_PASSWORD` copies parent's `passwd` /
  `passwd.plain`); given a password (`passwd.init` or
  `$VNC_PASSWORD`), `start.sh` rewrites `passwd` (`vncpasswd -f`) and
  `~/.config/tigervnc/passwd.plain` / `~/.config/vnc-desktop/rdp-pass` (for `vnc-wayland` /
  `gnome-remote-desktop` images, or when the shared home already has them) so all logins
  match, deletes `passwd.init`, and unsets `VNC_PASSWORD`.
  Passwords go to helpers on stdin, never on a command line.
- **Session indirection**: `~/.config/tigervnc/xstartup` only runs `/usr/local/bin/vnc-session`
  under `dbus-launch`, so homes work across images. Shared `container/vncserver-wrapper`
  (`/usr/local/bin/vncserver` in every `vnc` stage) runs foreground `Xtigervnc`/`Xvnc` +
  `xstartup`, sets `XDG_SESSION_TYPE=x11` and `XAUTHORITY=/tmp/.Xauthority` (on tmpfs so
  shared homes accumulate no stale cookies/locks), and exits when either ends. It writes a
  real MIT cookie there (plus a wildcard-host entry, with `xauth`) and starts Xvnc with
  `-auth` and `-ac`: the cookie is valid for programs that insist on one (Open Terminal's
  desktop tools), while clients without it still connect (`podman exec`, which has only
  the image's `DISPLAY=:1`; gnomewl's `xfreerdp3`, whose `XAUTHORITY` is mutter's).
  Enforcing the cookie would protect nothing: the socket is only in the container's `/tmp`
  (`-nolisten tcp`). On `SIGTERM`/`SIGINT`
  (`podman stop`), it keeps the X server up while closing user windows (`SIGTERM` to
  browser/Electron PIDs, `xdotool windowclose` to other non-shell windows, up to
  `VNC_STOP_GRACE` seconds, default `5`) before stopping the session and X server.
  `_d_session_sh` finds the session as its non-X-server child.

## 4. `vnc-pkg` and `d_commit` / `d_commit_watch`
- `/usr/local/sbin/vnc-pkg` (sudo-allowed) + `/usr/local/bin/vnc-pkg` wrapper (handles
  `podman exec` putting `/usr/local/sbin` before `/usr/local/bin` via self-elevation):
  `vnc-pkg {upgrade|install PKG...|remove PKG...}` across apt/dnf/pacman with strict
  package-name validation, cleans cache/lists, drops root via `setpriv` to write
  `~/.config/vnc-desktop/{pkg.log,commit-requested}`.
- `d_commit` writes the instance's own tag `<image>:<tag>-<VNC port>` (`$d_commit_image`),
  never the built `<image>:<tag>` (uses `--pause=false` for cgroup-less nested podman; OCI
  format rejects `-m`):
  - `d_run`/`d_run_cmd` prefer `$d_commit_image` when it exists (warning if the built image
    is newer).
  - `d_uncommit` and `d_rm` remove it; `d_test` and `d_screenshots` ignore it (`d_use_commit=0`).
  - Desktops and agents always build on the built images only.

## 5. Prebuilt images (`d_pull`, `release-images.yml`, `release-nvidia-images.yml`)
- `.github/workflows/release-images.yml` (on a published release, or `workflow_dispatch`
  with `userid`/`user_uid`/`user_gid`, optional `antigravity_version`, and `push` off for
  a dry run) builds the Ubuntu `gnome-<agent>` targets natively on `amd64` and `arm64`
  runners, smoke-tests them, and pushes multi-arch manifests to
  `ghcr.io/<repo owner>/vnc-desktop-ubuntu` (`d_registry` in `env.rc` must match). Image
  descriptions come from `env.rc` (`_d_desc`); a new published target needs its own
  `desc_*`/`TAG_*` lines in the workflow and a line in `docs/README.md` "Prebuilt images
  (GHCR)".
- `.github/workflows/release-nvidia-images.yml` (on a published release, or
  `workflow_dispatch` with `distro` selector `all|nvpt|nvjax|nvcdl`, user/version args,
  and `push` dry-run toggle) builds the three NVIDIA NGC `gnome-antigravity` images
  (`vnc-desktop-nv{pt,jax,cdl}:gnome-antigravity-<ver>`) in a per-distro × per-arch
  matrix (`amd64` + `arm64`), smoke-tests them (without GPU), and publishes multi-arch
  manifests to GHCR.
- `d_pull` pulls `$d_registry/<image>:<tag>` and tags it `localhost/<image>:<tag>` for
  `d_run`; it fails with "a local d_build is required" when `d_registry` is empty or the
  tag isn't published, and warns when the image user (default `ed`, `1001:1001`) differs
  from `d_user`. Covered by the `d_pull` unit tests in `tests/test_env.sh`.

## 6. Networking, TLS, and nested podman
- Published on all interfaces by default (trusted LAN); `d_bind=127.0.0.1` in `.env`
  restricts `d_run` to localhost.
- Default `d_run_opts=("-d" "--cap-add=NET_RAW")` (container-level options only: must not
  conflict with `podman run --pod`); `d_podrun_opts=()` holds pod-or-run options
  (`--network`, extra `-p`, `--dns`, `--add-host`, `--userns=...`) passed to `podman run`
  standalone or `podman pod create` when `d_pod` is set (ignored by `d_run_cmd`). Mounts
  use `label=disable` (not `:z`).
- **noVNC HTTP + HTTPS**: `websockify` runs with `--cert`/`--key` (no `--ssl-only`).
  `start.sh` uses `~/.config/vnc-desktop/novnc.{crt,key}` (copied by `d_run` from
  `d_novnc_cert`/`d_novnc_key`) or generates self-signed `novnc-self.{crt,key}` on first
  boot (`openssl` in every `vnc` stage). HTTPS is required from other hosts for noVNC's Web
  Crypto secure context (e.g. wayvnc login).
- **Nested podman**: `/etc/subuid`/`/etc/subgid` fit inside 0..65535 (`subgid` adds
  `<user>:0:1` so nested root can write shared apt cache `partial/`); `newuidmap`/`newgidmap`
  use file caps (not setuid); `nested.conf` sets `cgroups = "disabled"`, `utsns = "host"`,
  `events_logger = "file"`; `/usr/local/bin/vnc-podman-sock` (`container/vnc-podman-sock`,
  in every `base` stage) starts systemd-less `podman system service --time=0` on
  `${XDG_RUNTIME_DIR:-/tmp/runtime-<uid>}/podman/podman.sock` on demand; `d_run` passes
  `/dev/fuse`, `/dev/net/tun`, `unmask=/proc/*`, `--pids-limit $d_pids_limit` (16384). No
  seccomp relaxation without asking.
- **Open (pasta debug)**: optional `d_podrun_opts=("--network=pasta:-T,5201,--map-gw")`
  (put `-T` before `--map-gw` on podman 4.9; `-T 5201` forwards container `127.0.0.1:5201`
  → host `127.0.0.1:5201`, `--map-gw` routes to host gateway) — `iperf3` to parent 5201
  wasn't working when tested; see `TODO.md`.
- **Network hook (`_d_run_net`)**: `d_run` copies `d_run_opts` (container-level options,
  extended by layers' wrappers such as desktops' `VNC_DESKTOP` and sshd's `VNC_PODMAN_SOCK`)
  into a local `_d_opts`, puts its own `-p` options (VNC, noVNC, RDP) plus `d_podrun_opts`
  (including sshd's `-p …:2222`) into a local `_d_pub`, then calls `_d_run_net`, a no-op
  that a layer overrides (eval-wrapped) to validate/rewrite them for this run; a non-zero
  status stops `d_run`. With `d_pod` unset the `podman run` line is unchanged. Plan 05's
  `d_net` should use the same hook.
- **Pods (`container/pod/env.rc`, `d_pod=NAME`)**: the hook refuses pod-conflicting flags
  in `_d_opts` (`d_run_opts` — `--network`/`--net`, `-p`/`--publish`, `--dns`, `--add-host`,
  `--ip`/`--mac-address`, `--userns`/`--uidmap`/`--gidmap`, and `--hostname`/`--ipc`/`--pid`
  when shared in `d_pod_share`) rather than silently rewriting them, passes `_d_pub`
  (instance ports + `d_podrun_opts`) plus `d_pod_ports` (with `d_bind`) to `podman pod
  create --share net --userns=keep-id --shm-size=<the run's last --shm-size>` (omitting the
  default `--userns=keep-id` when `_d_pub` sets `--userns`), and replaces `_d_pub` with
  `--pod NAME`. Facts from podman 5.7 (nested): `run --pod` refuses `-p` ("ports must be
  defined when the pod is created") and an explicit `--userns` ("--userns and --pod cannot
  be set together"), silently accepts `--network` by detaching the container from the pod's
  network namespace (dropping published ports), and accepts `PODMAN_USERNS=keep-id` in the
  environment; a member's `--shm-size` is ignored (the pod's applies); with `--share net`
  the containers keep their
  own UTS, so `--hostname` stays legal on the host (nested, `utsns = "host"` refuses it as
  always, and `d_run` already drops it there). An existing pod must publish the instance's
  host ports (`podman pod inspect … .InfraConfig.PortBindings`, field `HostIP` not `HostIp`)
  and contain no other container with a `D_NAME` env (one desktop per pod). `d_pod_create`
  runs `d_run` with `_d_pod_create_only=1`, where the hook returns 3 after creating the pod.
  `d_test`/`d_screenshots` run with `d_pod=''`; `d_run_cmd` doesn't call the hook.
- **Missing image**: `d_run` and `d_run_cmd` call `_d_need_image` first (after
  `_d_need_target`, before the home or anything else is created): with neither the committed
  nor the built image, they fail with "build it with … d_build (or d_pull if it is published
  in $d_registry)" instead of podman's short-name resolution error. `d_pod_create` goes
  through `d_run`, so it needs the image too. In `tests/test_env.sh` the stub reports built
  images (tag not ending in a VNC port) as existing unless listed in `STUB_MISSING`, and
  `run_env` sets `d_dotenv=/dev/null` so the repo's `.env` never leaks into the tests.

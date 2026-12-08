# Podman: Mix-and-Match Nested Images, Nested Homes & Podman Desktop Plan

> **Design Status:** **Implemented (Waves 1B & 2B complete)** (`/grill-me` review complete)
> - **Nested ↔ Host Mix-and-Match (Minimal & Composable):**
>   1. **`d_img_pull_from` & `d_img_push_to`** streaming `podman save --format oci-archive | podman load` across the container boundary (no SSH prerequisite, works on running containers via `d_exec` and stopped homes via `d_run_cmd`).
>   2. **Manual `d_home_dir=<nested_home_path>`** (from [Plan 02](02-shared-homes-and-unified-images.md)) to boot a top-level host container directly on a nested container's home directory (`$parent_home/Containers/<nested_name>`), guarded by the cross-level sequential active-container lock—**no separate `d_promote_nested` command needed**.
> - **Podman Desktop:**
>   1. Ship `/usr/local/bin/vnc-podman-sock` in `base` (systemd-less `podman system service --time=0` on `/tmp/runtime-<uid>/podman/podman.sock`).
>   2. Ship `install_podman_desktop` in `container/cli-installers/` (installs into `$HOME/.local/` on any desktop with 0 MB base-image bloat).
>   3. Ship `d_podman_remote` helper (`podman system connection add` over `d_ssh=1`) so **Host Podman Desktop** can attach to and inspect nested Podman engines inside instances.

---

## 1. Storage & UID/GID Equivalence (Why Minimal Mix-and-Match Works)

From [../../env.rc](../../env.rc#L430) (`PODMAN_USERNS=keep-id`) and [../../container/nested-subids](../../container/nested-subids):

1. **Primary User Files Have Identical Host UID/GID (`keep-id` × `keep-id`):**
   - Host `d_run` maps host `$d_user` (e.g. `1001`) → outer container `1001`.
   - Nested `d_run` inside the outer container *also* uses `keep-id`, mapping outer `1001` → nested `1001` (= **host `1001`**).
   - Therefore, every user file inside `$parent_d_home/Containers/7201-u26-lxqt-6901` is **already owned by `$d_user` on the host filesystem** and can be mounted directly by a top-level host container via `d_home_dir=...` without `chown`!
2. **Subordinate UIDs Migrate Automatically on Boot:**
   - If that nested home itself holds double-nested container storage (`~/.local/share/containers/storage`), [../../container/start.sh](../../container/start.sh#L59-L65) automatically runs `sudo /usr/local/sbin/nested-subids` + `podman system migrate` whenever `/etc/subuid` / `/etc/subgid` changes between nested and top-level boots.
3. **Why Images Must Stream via `podman save | podman load`:**
   - You cannot bind-mount host `~/.local/share/containers/storage` directly into a container's user namespace without sub-UID mismatch corruption. Streaming an OCI archive over stdin/stdout translates layer ownership cleanly across the userns boundary in memory with zero temporary disk files.

---

## 2. Locked Design: Nested Image & Home Mix-and-Match

### 2.1 `d_img_pull_from` & `d_img_push_to` (`container/nested-mix/env.rc`)

1. **`d_img_pull_from <container_or_home> <nested_image[:tag]> [host_image[:tag]]`** (Pull image *from* a container into host Podman):
   - **When `<container>` is running:**
     ```bash
     podman exec "$src" setpriv --inh-caps=-all --ambient-caps=-all \
         podman save --format oci-archive "$nested_img" \
         | podman load
     ```
   - **When `<container>` is stopped (or a `<home_dir>` path is passed):**
     Runs a one-shot throwaway container (`podman run --rm` with `setpriv` and `-v "$src_home:/home/$d_user"`) executing `podman save --format oci-archive "$nested_img"` piped straight into host `podman load`—no need to boot the parent's VNC desktop!
   - **Optional `[host_image[:tag]]` retag:** Automatically `podman tag`s the loaded image on the host (for example, retagging a nested `d_commit` snapshot `vnc-desktop-ubuntu:lxqt-2604-6901` to match a host slot `vnc-desktop-ubuntu:lxqt-2604-6905`, or updating `localhost/vnc-desktop-ubuntu:lxqt-2604`).

2. **`d_img_push_to <container> [host_image[:tag]]`** (Push image *from* host Podman into a running container):
   - Defaults `[host_image[:tag]]` to the currently selected `localhost/$_d_image:$_d_tag`.
   - Streams `podman save --format oci-archive "$host_img" | podman exec -i "$dst" setpriv --inh-caps=-all --ambient-caps=-all podman load`.
   - Lets an agent inside a container receive a prebuilt `browser` or `<desktop>` base layer from the host in seconds instead of rebuilding Layer 1/2 nested.

3. **`d_img_list_in <container_or_home>`:**
   - Convenience listing (`podman images` inside the target container or stopped home) so you can see exact nested tags and committed snapshots before pulling.

### 2.2 Booting a Host Container from a Nested Home (and Vice Versa) via `d_home_dir`

Using `d_home_dir` from [Plan 02](02-shared-homes-and-unified-images.md):

```bash
# 1. Optional: pull an experimental or committed image built inside u26-gnome-agy-7201
d_img_pull_from u26-gnome-agy-7201 vnc-desktop-ubuntu:lxqt-2604-6901 vnc-desktop-ubuntu:lxqt-2604-6905

# 2. Stop the nested container inside u26-gnome-agy-7201 (if running), then boot its home directly on the host!
d_select 5
d_target=lxqt d_home_dir="$d_dir/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901" d_run
```

- **Cross-Level Sequential Lock Check (in `d_run`):**
  - Before starting on `d_home_dir=.../u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901`:
    - Host `d_run` verifies no top-level running container mounts that path **and**, if parent `u26-gnome-agy-7201` is running, checks `podman exec u26-gnome-agy-7201 podman ps` to verify no nested container inside `u26-gnome-agy-7201` currently mounts `/home/$d_user/Containers/7201-u26-lxqt-6901`!
    - Conversely, when running nested inside `u26-gnome-agy-7201`, if a host container has locked that home (recorded via an advisory lockfile or `podman` check), `d_run` refuses cleanly until the other container stops.
- **Credential Refresh:** Because nested homes created without `$VNC_PASSWORD` only received an 8-char copied `passwd`, Plan 02's `_d_vnc_password` / `start.sh` fix automatically populates `passwd.plain` / `rdp-pass` when booting that nested home on a host Wayland / `gnomewl` target!

---

## 3. Locked Design: Podman Desktop Integration

### 3.1 `/usr/local/bin/vnc-podman-sock` in Every `base` Stage
Because containers have no `systemd --user` socket activation, ship a tiny helper `/usr/local/bin/vnc-podman-sock` in `container/vnc-podman-sock` (`COPY`ed into `deb`, `fedora`, `archlinux`, and `nvidia` base stages):
- Ensures `XDG_RUNTIME_DIR` (default `/tmp/runtime-$(id -u)`, mode `700`, on `--tmpfs=/tmp`) and `$XDG_RUNTIME_DIR/podman` exist.
- Checks whether `$XDG_RUNTIME_DIR/podman/podman.sock` responds to `_ping`; if not, removes any stale socket, launches `podman system service --time=0 "unix://$sock"` in the background (with ambient caps stripped via `setpriv`), waits until ready, and prints the socket URI (`unix:///tmp/runtime-<uid>/podman/podman.sock`).
- Started automatically at boot when `d_ssh=1` (`VNC_PODMAN_SOCK=1`, opt out with `d_podman_sock=0`) so host `d_podman_remote` connections survive `podman restart`; otherwise started on demand by `install_podman_desktop`'s wrapper or `d_podman_remote`. Also powers `DOCKER_HOST`/`CONTAINER_HOST` tools inside containers.

### 3.2 `install_podman_desktop` in `container/cli-installers/` (In-Container GUI, 0 MB Image Bloat)
- Downloads the official Podman Desktop Linux release archive matching `uname -m` (`x64` / `arm64`) into `~/.local/opt/podman-desktop`.
- Runs an `ldd` check on the binary (all Electron shared libs are already satisfied by `browser`'s Chrome dependencies).
- Writes `~/.local/bin/podman-desktop`:
  1. Calls `/usr/local/bin/vnc-podman-sock` and exports `XDG_RUNTIME_DIR` + `DOCKER_HOST`.
  2. `exec ~/.local/opt/podman-desktop/podman-desktop --no-sandbox --password-store=basic "$@"`.
- Writes `~/.local/share/applications/podman-desktop.desktop` + icon so it appears immediately in the desktop application menu—and **persists across image rebuilds and shared homes**!

### 3.3 `d_podman_remote` Helper (Host Podman Desktop → Nested Podman over `d_ssh=1`)
In `container/nested-mix/env.rc`:
- `d_podman_remote [add|rm]`:
  1. Verifies the selected instance is running with `d_ssh=1` (`_d_ssh_published`) and an enrolled SSH key.
  2. Runs `d_exec /usr/local/bin/vnc-podman-sock` inside the instance to ensure its API socket is listening.
  3. Registers (or removes) the connection on the host via:
     ```bash
     podman system connection add "$d_name" \
         --identity "$identity_privkey" \
         "ssh://$d_user@127.0.0.1:$ssh_port/tmp/runtime-$remote_uid/podman/podman.sock"
     ```
  4. **Host Podman Desktop** (as well as `podman --connection "$d_name" ps` and `podman image scp`) immediately discovers and manages the instance's nested containers and images!

---

## 4. Implementation & Test Plan

1. **Step 1 (`vnc-podman-sock`):** Add `container/vnc-podman-sock`, allow-list in `.containerignore` and `tests/shellcheck.sh`, `COPY` into `deb`, `fedora`, `archlinux`, and `nvidia` Containerfiles, and assert `vnc-podman-sock` serves `/libpod/_ping` in `tests/tests.sh`.
2. **Step 2 (`container/nested-mix/env.rc`):** Implement `d_img_pull_from`, `d_img_push_to`, `d_img_list_in`, and `d_podman_remote`; wire into `env.rc`, `tests/shellcheck.sh`, and `tests/test_env.sh`.
3. **Step 3 (`install_podman_desktop`):** Add `container/cli-installers/install_podman_desktop` (`amd64` + `arm64`), test launch via `d_exec -s -d podman-desktop` + `tests/screenshot.sh`, and document in `docs/README.md`.

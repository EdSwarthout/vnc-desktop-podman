# Podman: Mix-and-Match Nested Images, Nested Homes & Podman Desktop Plan

## 1. Problem Statement & Use Cases

Because coding agents (`antigravity`, `claude`, `opencode`, `codex`, `cursor`) frequently run **inside** a `vnc-desktop-podman` container instance (`$container` set) and use **nested rootless Podman** to build, test, and prototype new images and containers, two storage trees exist side by side:

1. **Host Podman & Host Homes:**
   - Images live in host `~/.local/share/containers/storage`.
   - Instance homes live in `$d_dir/<name>` (e.g. `~/.local/share/vnc-desktop/u26-gnome-agy-7201`).
   - Can use host NVIDIA GPU CDI (`d_gpu=1`), host DRI render nodes, and LAN port bindings.
2. **Nested Podman & Nested Homes (inside container `u26-gnome-agy-7201`):**
   - Nested images live inside the parent container's home volume: `$parent_d_home/.local/share/containers/storage`.
   - Nested instance homes live inside `$parent_d_home/Containers/<parent_port>-<name>` (e.g. `$parent_d_home/Containers/7201-u26-lxqt-6901`).
   - Isolated from the host's Podman daemon/storage, **cannot** use NVIDIA CDI GPUs (`/dev/nvidiactl` absent nested), and ports are only published inside the parent container.

### Key Workflows to Enable ("Mix and Match")
1. **Image Pull from Container (Nested → Host, and Host → Nested):** Pull an image that an agent built or committed *inside* a container out into the host's Podman storage (or push a host-built base image into a container so nested builds don't re-build/re-pull from scratch!).
2. **Create Host Container from Nested Container Image:** Promote a prototype/committed nested image straight into a top-level host container (e.g. to attach a real NVIDIA GPU via `d_gpu=1`, publish ports to the LAN, or keep it after deleting the parent sandbox).
3. **Create Host Container from Nested Container Home (and Vice Versa):** Take a nested home (`$parent_d_home/Containers/7201-u26-lxqt-6901`) and boot it as a top-level host container—or mount an existing host home inside a nested container for safe sandboxed experimentation.
4. **Podman Desktop Integration:** Provide a GUI for managing containers, images, volumes, and logs—both **inside** a VNC desktop container (driving nested Podman without systemd) and **on the host** (driving both host Podman and remote-attached nested Podman engines).

---

## 2. Technical Deep-Dive: Storage & UID/GID Mapping Proof

Understanding why nested homes work on the host (and where the traps lie) comes straight from [env.rc](../../env.rc#L430) and [container/nested-subids](../../container/nested-subids):

- **Primary User Files Match Host UID/GID (`keep-id` × `keep-id`):**
  - Host `d_run` runs with `PODMAN_USERNS=keep-id`: host UID `1001` (`$d_user`) maps to outer container UID `1001`.
  - Inside the outer container, `env.rc` *also* exports `PODMAN_USERNS=keep-id`: outer container UID `1001` maps to **nested container UID `1001`**!
  - **Result:** Every normal user file inside a nested home (`$parent_d_home/Containers/7201-u26-lxqt-6901/*`—code, `.config`, `.bashrc`, `.ssh`, `uv` venvs) is **already owned by host UID `1001` (`$d_user`) on the host filesystem**! No `chown` is needed to boot a nested home on the host!
- **Where Subordinate UIDs Differ (Double-Nested Storage & Nested Podman Graphroot):**
  - Files owned by *other* UIDs inside a container (e.g. `root` UID `0` or `_apt` inside a nested `containers/storage` overlay layer) are mapped to subordinate UIDs (`1..1000`, `1002..65535` inside the outer container → host subuids `100000+`).
  - **Good news:** When a nested home is booted directly on the host (1 level deep instead of 2 levels deep), [container/start.sh](../../container/start.sh#L59-L65) automatically runs `sudo /usr/local/sbin/nested-subids` followed by `podman system migrate` whenever `/etc/subuid` / `/etc/subgid` differs!
  - **Why you MUST NOT bind-mount host `~/.local/share/containers/storage` directly into a container:** Host storage uses 65,536 subuids (`100000..165535`) plus host user `1001`, whereas inside the outer container `0` is host subuid `100000` and subid extents split around `1001`. Direct graphroot sharing corrupts layer ownership; **streaming OCI archives or `podman image scp`** cleanly translates layer tarballs across the userns boundary!

---

## 3. Proposed Design: Nested Image & Home Mix-and-Match (`container/nested-mix/env.rc`)

Following the `self-contained-layer` pattern, add helpers in `container/nested-mix/env.rc` (or top-level `env.rc`):

### 3.1 Image Pull from Container & Push to Container

1. **`d_img_pull_from <container_name> <image[:tag]> [host_tag]`** (Pull image *from* a running container's nested Podman into host Podman):
   - **Primary transport (Zero temp disk, zero SSH setup required):**
     ```bash
     podman exec "$src_container" setpriv --inh-caps=-all --ambient-caps=-all \
         podman save --format oci-archive "$nested_img" \
         | podman load
     ```
     *(Optional faster incremental path when images share base layers: `podman image scp` over `d_ssh` port `ssh://$d_user@127.0.0.1:$ssh_port`, or skopeo/podman `--remote` over a forwarded `podman.sock`, which transfers **only changed layers** instead of re-streaming `base`/`browser`/`gnome`!)*
   - Retags the loaded image on the host (e.g. `localhost/vnc-desktop-ubuntu:lxqt-2604` or an instance commit tag `localhost/vnc-desktop-ubuntu:lxqt-2604-6905`).

2. **`d_img_push_to <container_name> [image[:tag]]`** (Seed a host-built image *into* a running container's nested Podman):
   - Streams `podman save "$host_img" | d_exec -i podman load` (or incremental `podman image scp` when `d_ssh=1`).
   - Huge developer productivity win: inside an instance, an agent testing a Layer 3 `<desktop>-<agent>` change no longer needs to rebuild `base` → `vnc` → `browser` → `<desktop>` inside nested Podman—it receives the cached parent image from the host in seconds!

3. **Pulling from an *Exited* Container's Home (`d_img_pull_from_home <home_dir> <image[:tag]>`):**
   - What if the parent container is **stopped**? Spin up a 2-second throwaway `d_run_cmd podman save "$nested_img" | podman load` on that parent's home without even starting its VNC desktop!

### 3.2 Create Host Container from Nested Container Image & Nested Home

1. **`d_promote_nested <parent_container_or_home> <nested_instance_name> [host_slot_N]`:**
   - End-to-end promotion of a nested instance (e.g. `7201-u26-lxqt-6901` inside `u26-gnome-agy-7201`) to a top-level host instance (e.g. `u26-lxqt-6905` on slot `N=5`, or next free slot via `d_run_new`):
     1. **Safety check:** Verify `7201-u26-lxqt-6901` is **stopped** inside `u26-gnome-agy-7201` (or stop it cleanly first so Chrome/SQLite/nested-podman flush cleanly).
     2. **Image check / promotion:** Check whether the nested instance has a committed image (`<image>:<tag>-6901`) or a custom nested-built `<image>:<tag>` inside the parent container; if so (or if `--with-image` is passed), pull it to the host via `d_img_pull_from` (and retag committed `-6901` → `-<new_host_vnc_port>`!).
     3. **Home Linking / Move / Copy (`--mode=move|copy|bind`, default `move` or `bind`):**
        - Locate nested home at `$parent_d_home/Containers/7201-u26-lxqt-6901`.
        - **`--mode=bind` (Mix-and-Match in place!):** Keep the home at `$parent_d_home/Containers/7201-u26-lxqt-6901` (or move it to a shared home `$d_dir/home-<name>` and symlink `$parent_d_home/Containers/...` to a relative mount or bind-mount `-v` into the parent!) so **both** host and nested workflows can take turns booting it!
        - **`--mode=move`:** Move directory to `$d_dir/$new_d_name` (`mv` on same filesystem is instantaneous `O(1)` rename!).
        - **`--mode=copy`:** Clone via `podman unshare cp -a` (using `podman unshare` so any double-nested sub-UID files copy without `EACCES`!).
     4. **Credential fixup:** If the nested home only received a copied 8-char `passwd` (no `passwd.plain` or `rdp-pass`) and is being booted on `labwc`/`gnomewl`, `_d_vnc_password` refreshes via `passwd.init` from host `$VNC_PASSWORD`.
     5. Boot top-level `d_run` on host slot `N`!

2. **Reverse Direction — `d_demote_to_nested` / Mounting Host Homes into a Parent Instance:**
   - Pass `-v "$host_target_home:/home/$d_user/Containers/$nested_name"` (or `d_extra_homes=(...)` in `env.rc`) when starting a parent agent container so an AI agent inside the parent container can inspect, test, or run a nested container against that specific workspace/home without exposing your entire host `$d_dir`!

---

## 4. Podman Desktop Integration Plan

### 4.1 Why Podman Desktop Needs Special Handling in `vnc-desktop-podman`
- **No systemd inside containers:** Podman Desktop is an Electron GUI that talks to Podman over a REST API Unix socket (`$XDG_RUNTIME_DIR/podman/podman.sock`). On normal Linux hosts, `systemd --user` socket-activates `podman.socket`. Inside our containers, there is no `systemd` and `XDG_RUNTIME_DIR` is not set by default on X11 desktops!
- **Electron in Rootless Container:** Like Antigravity, OpenCode, and Cursor, Podman Desktop requires `--no-sandbox` (and `--password-store=basic` on desktops without `gnome-keyring`).

### 4.2 Option A: Podman Desktop *Inside* VNC Desktop Containers (`container/podman-desktop/`)
Package Podman Desktop as a self-contained layer (or installable runtime helper / `<desktop>-podman` target, and/or optional bundle in `devtools` / `omni`):

1. **Architecture-Neutral Binary Installation (`amd64` + `arm64`):**
   - Check upstream [podman-desktop/podman-desktop GitHub releases](https://github.com/podman-desktop/podman-desktop/releases): upstream publishes `podman-desktop-<ver>-linux-x64.tar.gz` and `podman-desktop-<ver>-linux-arm64.tar.gz` (verify `arm64` tarball availability per release; validate shared libs at build time with `ldd` just like `antigravity`).
   - Extract to `/opt/podman-desktop` and create `.desktop` launcher `/usr/share/applications/podman-desktop.desktop`.

2. **Smart Wrapper (`/usr/local/bin/podman-desktop`) — Auto-Starting `podman.sock` Without Systemd:**
   ```bash
   #!/bin/bash
   set -e
   export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp/runtime-$(id -u)}"
   mkdir -p -m 700 "$XDG_RUNTIME_DIR/podman"
   sock="$XDG_RUNTIME_DIR/podman/podman.sock"
   if ! curl -sf --unix-socket "$sock" http://d/v5.0.0/libpod/_ping >/dev/null 2>&1; then
       rm -f "$sock"
       podman system service --time=0 "unix://$sock" >/tmp/podman-service.log 2>&1 &
       for _ in $(seq 30); do
           curl -sf --unix-socket "$sock" http://d/v5.0.0/libpod/_ping >/dev/null 2>&1 && break
           sleep 0.2
       done
   fi
   export DOCKER_HOST="unix://$sock"
   exec /opt/podman-desktop/podman-desktop --no-sandbox --password-store=basic "$@"
   ```
   - Notice how clean this is:
     - Zero background cost when Podman Desktop is not running!
     - Starts `podman system service --time=0` on demand in `/tmp/runtime-<uid>/podman/podman.sock` (`--tmpfs=/tmp` automatically cleans stale sockets across container restarts!).
     - Also enables Docker-socket-compatible tools (`DOCKER_HOST`, Testcontainers, `lazydocker`, VS Code / Cursor Docker extensions) inside the container!

### 4.3 Option B: Host Podman Desktop Connecting to Nested Containers (`d_podman_remote`)
For users running **Podman Desktop on their Linux/macOS/Windows host**:
- Host Podman Desktop natively sees all top-level `vnc-desktop-*` containers and `org.opencontainers.image.description` labels!
- **Connecting Host Podman Desktop to an Instance's *Nested* Podman Engine:**
  - Add a helper `d_podman_service` / `d_podman_remote_add` (using Dropbear SSH `d_ssh=1`!):
    1. Starts `podman system service --time=0 unix:///tmp/runtime-<uid>/podman/podman.sock` inside the container (or via `sshd-start.sh` when `VNC_PODMAN_SOCK=1`).
    2. Registers the nested engine on the host via:
       ```bash
       podman system connection add "$d_name" \
           --identity ~/.ssh/id_ed25519 \
           "ssh://$d_user@127.0.0.1:$ssh_port/tmp/runtime-$uid/podman/podman.sock"
       ```
    3. Host **Podman Desktop** (and host `podman --connection $d_name ps` / `podman image scp $d_name::<img:tag> localhost::<img:tag>`) immediately sees and manages the nested containers & images inside `$d_name`—and `podman image scp` gets native layer-deduplicated transfers between host and nested Podman!

---

## 5. Implementation Phases & Verification

1. **Phase 1 — `podman.sock` Helper & `d_img_pull_from` / `d_img_push_to`:**
   - Ship `/usr/local/bin/vnc-podman-sock` in `base` (tiny 20-line script that ensures `podman system service` is listening on `/tmp/runtime-<uid>/podman/podman.sock`).
   - Implement `d_img_pull_from`, `d_img_push_to`, and `d_podman_connection` in `container/nested-mix/env.rc`.
2. **Phase 2 — `d_promote_nested` (Nested Home + Committed Image → Host Container):**
   - Implement `d_promote_nested` with `--mode=move|copy|bind`, lock checks, `podman unshare` copy support, and committed-tag port rewriting.
   - Test round-trip: create nested instance → write file + `vnc-pkg install` + nested `d_commit` → stop nested → `d_promote_nested` to host → verify file, installed package, and `tests/tests.sh` pass on promoted host container!
3. **Phase 3 — Podman Desktop Layer (`container/podman-desktop/`):**
   - Add `container/podman-desktop/{Containerfile,env.rc,README.md}` (or CLI installer `install_podman_desktop` into `~/.local/opt/podman-desktop` + `~/.local/share/applications/` so **any** desktop image can install Podman Desktop into `$HOME` on demand without rebuilding the image!).
   - *Design highlight:* An `install_podman_desktop` script in `container/cli-installers/` (just like `install_claude` / `install_t3code`) means **every existing image** gets Podman Desktop in 1 command with 0 MB base image bloat, while an optional `lxqt-podmandesktop` / `gnome-podmandesktop` stage bakes it in!

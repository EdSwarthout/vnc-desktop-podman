# Nested Podman Mix-and-Match & Remote Socket (`container/nested-mix/`)

Helpers for moving container images between the host and an instance's nested rootless
Podman storage, running a host container directly on a nested instance's home directory,
and attaching Host **Podman Desktop** (or `podman --connection`) to an instance's nested
Podman engine over Dropbear SSH.

Sourced automatically by the top-level [../../env.rc](../../env.rc). Every `base` stage
also installs `/usr/local/bin/vnc-podman-sock` ([../vnc-podman-sock](../vnc-podman-sock)).

## Commands

### 1. List, pull, and push images across the container boundary

Nested Podman stores its layers in `$d_home/.local/share/containers/storage` (or
`storage-cni` on Ubuntu 24.04 NGC images) under nested subordinate UIDs, so host Podman
cannot bind-mount that storage directly. These helpers stream OCI archives over
`podman save --format oci-archive | podman load` with zero temporary disk files and no SSH
requirement—working on **running containers** (`podman exec`), **stopped containers**, and
**raw home directories** (via a one-shot throwaway container):

```bash
source ./env.rc

# List images inside the selected instance (pass @ or omit), another container, or a home path:
d_select 1
d_img_list_in
d_img_list_in u26-gnome-agy-7201
d_img_list_in "$d_dir/u26-gnome-agy-7201"

# Pull an image (built or committed nested) out into host Podman:
d_img_pull_from u26-gnome-agy-7201 vnc-desktop-ubuntu:lxqt-2604
# Pull and retag a nested d_commit snapshot (-6901) for host slot 5 (-6905):
d_img_pull_from u26-gnome-agy-7201 vnc-desktop-ubuntu:lxqt-2604-6901 :lxqt-2604-6905

# Push a host-built base/desktop image into an instance so nested builds reuse it:
d_target=gnome d_select 1
d_img_push_to u26-gnome-agy-7201               # pushes current $_d_image:$_d_tag
d_img_push_to @ vnc-desktop-ubuntu:browser-2604
```

### 2. Run a host container on a nested container's home (`d_home_dir`)

Because both outer and nested instances run with `PODMAN_USERNS=keep-id`, user files in a
nested home (`$parent_home/Containers/<nested_name>`) already belong to `$d_user` on the
host, and `start.sh` automatically runs `nested-subids` + `podman system migrate` when
sub-UID maps change:

```bash
# Stop the nested container inside u26-gnome-agy-7201 first (d_run enforces sequential home locking),
# then boot that exact home as a top-level host instance:
d_select 5
d_target=lxqt d_home_dir="$d_dir/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901" d_run
```

### 3. Systemd-less Podman API socket (`vnc-podman-sock`) & Host Podman Desktop (`d_podman_remote`)

Inside any instance (which has no `systemd --user` socket activation),
`/usr/local/bin/vnc-podman-sock` starts `podman system service --time=0` on demand in
`${XDG_RUNTIME_DIR:-/tmp/runtime-<uid>}/podman/podman.sock`:

```bash
# Inside a container:
vnc-podman-sock          # starts service if needed and prints unix:///tmp/runtime-<uid>/podman/podman.sock
vnc-podman-sock status   # running / stopped
vnc-podman-sock stop
```

From the host, `d_podman_remote` starts `vnc-podman-sock` inside an SSH-enabled instance
(`d_ssh=1`) and registers it with host `podman system connection`:

```bash
d_select 1
d_ssh=1 d_run
d_ssh_enroll
d_podman_remote          # adds connection "$d_name" (ssh://$d_user@127.0.0.1:<ssh_port>/tmp/runtime-<uid>/podman/podman.sock)

podman --connection "$d_name" ps
podman --connection "$d_name" images
d_podman_remote ls
d_podman_remote rm
```

Tested end to end over Dropbear (Podman 5.7 client, `d_ssh=1` Ubuntu `base`): Dropbear
forwards the Unix socket, so `podman --connection`, `podman save | podman --connection ... load`
and `podman --connection ... run` all work. Two things to know:

- The socket lives on the instance's `/tmp` (a tmpfs). With `d_ssh=1`, `d_run` passes
  `VNC_PODMAN_SOCK=1` and `start.sh` starts the socket at every boot, so the connection
  survives restarts. With `d_podman_sock=0` it starts only on demand: after a restart, run
  `d_podman_remote` again (it replaces the connection and restarts the socket).
- The first connection you add becomes podman's default. Plain `podman` still uses the
  local engine; only `podman --remote`, `podman-remote` and Podman Desktop follow the default.

Host **Podman Desktop** automatically discovers connections registered via
`podman system connection`, allowing you to inspect and manage nested containers and
images graphically from the host.

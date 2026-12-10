# Frequently Asked Questions (FAQ)

Common questions and troubleshooting notes for `vnc-desktop-podman`. For setup and day-to-day usage, see the [user guide](README.md) and [overview](../README.md).

## Why do files under `~/.local/share/containers/storage` have non-user UIDs/GIDs (and how do I delete them)?

In rootless Podman's overlay storage (`~/.local/share/containers/storage/overlay/`), **image `0:0` (`root:root`)** is stored on disk as your own UID/GID, while every **non-zero** image UID/GID is mapped into your subordinate ID ranges (`/etc/subuid` and `/etc/subgid`):

- Upstream base images already contain non-root files (for example `ubuntu:26.04`'s `/home/ubuntu` and `/var/cache/apt/archives/partial`), and `base` creates `/home/<user>` and `/opt/uv` owned by the container user's non-zero UID/GID.
- Inside a nested instance, `nested-subids` maps those non-zero IDs through the outer container's user namespace onto the host's sub-ID range (for example `100000+`). GIDs inside nested storage are also shifted by `1` because `/etc/subgid` includes `<user>:0:1` so nested builds can write to the shared apt cache.
- When you run an image with `--userns=keep-id` (as `d_run` does), Podman maps those files back to the expected UID/GID inside the container. The sub-ID ownership only appears when inspecting raw overlay layers on disk.

Because some of these non-root directories have restrictive permissions (such as mode `700` or `750`), plain `rm -rf`, `find`, or `ls` run as your normal user will fail with `Permission denied`.

### How to delete (or inspect) them with `podman unshare`

`podman unshare` runs a command inside your user namespace where you own all of your mapped sub-IDs, without needing host `root`:

- **Remove an entire instance (recommended from the host):** `d_rm [N]` (or `d_rm -f [N]`, plus `--rm-home` for shared or custom homes) already deletes the instance home directory using `podman unshare rm -rf`.
- **Delete manually from the host (without `root`):**
  ```bash
  podman unshare rm -rf "$d_dir/<instance-name>"
  # or remove only nested Podman storage and keep the rest of the home:
  podman unshare rm -rf "$d_dir/<instance-name>/.local/share/containers"
  ```
- **Clear nested storage from inside a container:**
  ```bash
  podman system reset
  # or remove the directory directly:
  podman unshare rm -rf ~/.local/share/containers
  ```
- **Inspect or archive without `Permission denied`:** wrap `find`, `ls`, or `tar` in `podman unshare` (for example `podman unshare find "$d_dir/<instance-name>/.local/share/containers" -ls`).

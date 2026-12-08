# TODO

Open issues, most important first. When one is done, delete it here and note the
outcome where it belongs (AGENTS.md, README.md, a commit message).

## TigerVNC v1.16.2+: install from upstream when the distro ships an older viewer

Install TigerVNC v1.16.2 (or newer) from upstream in distros whose repository still
ships an older `tigervnc-viewer` (e.g. Ubuntu 26.04 / Debian 13 ship 1.15). This
windowed keyboard-grab toggle is crucial for usability (especially nested `d_vnc`
without fullscreen):

- **`Ctrl+Alt+G`**: Grabs control of the keyboard and allows system keys (like
  `Alt+Tab`) to be sent to the remote session.
- **`Ctrl+Alt`**: Releases control of the keyboard and allows system keys to be used
  locally.

References:
- Release / source: https://github.com/TigerVNC/tigervnc/releases/tag/v1.16.2
- Prebuilt binaries: https://sourceforge.net/projects/tigervnc/files/stable/1.16.2
  (check architecture availability for both `amd64` and `arm64`).

## nvidia: nested podman stays on CNI until the base moves to Ubuntu 26.04

Ubuntu 26.04's podman 5 has no CNI: netavark + aardvark-dns only, and pasta for rootless
networks. The NGC images (Ubuntu 24.04) have podman 4.9.3 with CNI (`containernetworking-plugins`)
and pasta, but no netavark and no slirp4netns. Decided: stay on CNI (no netavark,
aardvark-dns or slirp4netns in the 24.04 image); move to netavark with the base. Until
then, keep in mind what an experiment in an nvpt instance (7601) found:

- `could not find "netavark" in one of [...]` came from a home that already had
  `~/.local/share/containers/storage/defaultNetworkBackend` saying `netavark` (written by
  a podman that had netavark). A fresh home picks `cni` (7603). Fix without netavark:
  write `cni` to that file, or set `network_backend = "cni"` under `[network]` in
  `~/.config/containers/containers.conf`.
- `vnc-pkg install netavark aardvark-dns` (noble universe, 1.4.0) works, and
  `podman info` then shows `networkBackend: netavark`.
- A user-created bridge network (`podman network create`) needs slirp4netns on podman
  4.9 (rootless-netns; pasta only takes that over in podman 5). After
  `vnc-pkg install slirp4netns`, it still fails with
  `failed to mount runtime directory for rootless netns: no such file or directory`.
  `XDG_RUNTIME_DIR` is unset in the instance; setting it to `/tmp/podman-run-1001` made
  no difference. Next guess: podman 4.9 wants a real `/run/user/$UID` (needs root to
  create).
- Not tested past that: the `mount proc` error (the CDI `params` mount and a stale
  pause process; the mount is fixed on the host since, see `container/nvidia/env.rc`)
  stopped every container, so no container ran on netavark at all. That fix doesn't
  change the decision above. 7601 went back to CNI (`defaultNetworkBackend` = `cni`)
  and its packages weren't kept (no `d_commit`).

When the base moves to 26.04: homes used with the 24.04 image have `cni` in
`defaultNetworkBackend`, which podman 5 can't use. Check whether it switches to netavark
by itself, or whether the file has to go (and `podman system reset` for old networks).

## nvidia: host `render` GID (e.g. 993) not added to container groups on podman 4.9

With `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes` (required
so Ubuntu 24.04's older podman 4.9 CDI parser can resolve `nvidia.com/gpu=all`, e.g. on
the DGX Spark), the host's `render` GID (e.g. 993) is not added to the container user's
supplementary groups. `d_run_nvidia` in `container/nvidia/env.rc` still adds `render` to
`/etc/group` unconditionally when GPU is enabled, which is harmless. Revisit once the host
and NGC images move past podman 4.9.

## `vnc-pkg` and the "no root for the user" decision

`vnc-pkg` lets the user install, remove and upgrade anything in the distro's repositories
as root (package scripts run as root). So the limit is now what the repositories contain,
not what the image contains. AGENTS.md says so, but it is a change to the earlier "no
root" design decision. Points to decide or document:

- Is repository-scoped root acceptable for every image, or should `vnc-pkg` be opt-in
  (a build arg, or only in some images)?
- `vnc-pkg remove` can remove packages the image depends on (`sudo`, `passt`, `podman`)
  and break the instance. A deny list of packages that can't be removed?
- Fedora's shared cache also holds repository metadata, and the user can write to it
  (it is the user's NFS directory), while root's dnf reads it. Packages are still
  signature-checked, so the risk is limited to holding back or downgrading packages.
  apt and pacman verify what they take from the cache.

## pasta: iperf3 can't reach the parent's port 5201

With `d_run_opts=("-d" "--network=pasta:-T,5201,--map-gw" "--cap-add=NET_RAW")` (`-T`
before `--map-gw` for podman 4.9, which otherwise drops the option after `--map-gw` and
adds its own `-T none`), `podman run` starts, but iperf3 in the instance still can't
reach a server on the parent's port 5201. The default `d_run_opts` no longer includes
the pasta options; the line above is in `env.rc`'s comment for `.env`. Not investigated:

- Is the server on the parent listening on 127.0.0.1 or only on another address?
  (`-T 5201` forwards the instance's 127.0.0.1:5201 to the parent's 127.0.0.1:5201.)
- Does `--map-gw` + `host.containers.internal:5201` work instead of `-T`?
- Try on a newer podman than 4.9, and nested as well as on the host.

## Wayland desktops: not done yet

Moved from the `wayland-desktops` skill; see it for how these desktops work.

- Does the FUSE clipboard work in a top-level instance? A top-level amd64 run.
- Real RDP client with `d_rdp=1`; Super+Space and other chords through noVNC in a real
  browser; Antigravity over Xwayland; keyboard layouts through RDP.
- `labwc` stages for Debian 13 (labwc 0.8.3) and Fedora 45 (labwc 0.20.2) — check `getcap`
  on their `labwc` binaries as on Arch. Arch: no sway (file cap).
- GPU: AMD render nodes are untested (top-level Intel: `hyprland` on hwd23 passed).
- Arch `labwc`/`hyprland`: drop `neatvnc-rebuild` once Arch's neatvnc has `8057ec4`; Omarchy as a target.
- Dropped: KMS on vkms (host modprobe, root fakes, 1024x768, CPU anyway).

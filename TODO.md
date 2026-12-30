# TODO

Open issues, most important first. When one is done, delete it here and note the
outcome where it belongs (AGENTS.md, README.md, a commit message).

## nvidia: host `render` GID (e.g. 993) not added to container groups on podman 4.9

With `NVIDIA_CTK_CDI_GENERATE_FEATURE_FLAGS=no-additional-gids-for-device-nodes` (required
so Ubuntu 24.04's older podman 4.9 CDI parser can resolve `nvidia.com/gpu=all`, e.g. on
the DGX Spark), the host's `render` GID (e.g. 993) is not added to the container user's
supplementary groups. `d_run_nvidia` in `container/nvidia/env.rc` still adds `render` to
`/etc/group` unconditionally when GPU is enabled, which is harmless. Revisit once hosts
(such as the DGX Spark) move past podman 4.9.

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

With `d_podrun_opts=("--network=pasta:-T,5201,--map-gw")` (`-T`
before `--map-gw` for podman 4.9, which otherwise drops the option after `--map-gw` and
adds its own `-T none`), `podman run` starts, but iperf3 in the instance still can't
reach a server on the parent's port 5201. The default `d_podrun_opts` is empty;
the line above is in `env.rc`'s comment for `.env`. Not investigated:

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

## Desktop Environment (DE) install scripts (`install_desktop_*`)

GUI application installers under `container/cli-installers/` use the `install_app_*`
prefix so that `desktop` stays unambiguous and reserved for **Desktop Environments (DEs)**
— the full graphical workspace, window manager, and system suite. Add DE install scripts
to extend the unified `desktops` image beyond its current `lxqt` and `gnome-flashback`
sessions.

## Browser CLI control feature (`container/chrome/install_chrome_devtools`)

Fold `container/chrome/install_chrome_devtools` (currently specific to the `devtools`
image in `container/chrome/`) into a broader browser CLI control feature covering
browser automation, DevTools/MCP wiring, and CLI control across images.

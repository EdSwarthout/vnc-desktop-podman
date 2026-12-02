# GPU Render Node (`d_dri_render`)

Opt-in in `env.rc`, default CPU (Wayland desktops only; `hyprland` requires it).

- `_d_dri_node` resolves `d_dri_render`:
  - `auto` → first `/dev/dri/renderD*` whose `/sys/class/drm/<node>/device/vendor` is
    `0x8086` (Intel) or `0x1002` (AMD), never `0x10de` (NVIDIA: no Mesa driver in the image).
  - `/dev/dri/renderDNNN` → must exist (NVIDIA only warns); anything else fails `d_run`.
- `_d_run_args` adds `--device <node> --group-add keep-groups` (access through the host
  user's `render` group: the node shows as `nobody:nogroup` inside, groups as 65534;
  needs crun).
- **Never** hard-code `renderD128` (NVIDIA on the DGX Spark), **never** pass `card*`
  (drives the host's monitors) or all of `/dev/dri`.
- **Compositors**: `vnc-wayland` picks `gles2` on an openable non-NVIDIA node (else
  `pixman`); mutter (`gnomewl`) opens it itself ("Created gbm renderer", Mesa iris). The
  images already include Mesa (`libgl1-mesa-dri`, `mesa-libgallium`, `libgbm1`,
  `libegl-mesa0`).
- **Nested works**: the parent's `/dev/dri/renderD128` passes on with the same options, and
  `/sys/class/drm` (all host nodes) is visible for `auto`.
- **Verification**: check compositor fds (`ls -l /proc/<labwc|gnome-shell pid>/fd | grep renderD`;
  `d_test` checks this when `d_dri_render` is set), and GPU time in
  `/proc/<pid>/fdinfo/<fd>` (`drm-driver: i915`, `drm-engine-render` growing).
- **Known hosts**: hwd23 (amd64) `renderD128` = Intel UHD 770 (iris), `renderD129` = NVIDIA
  RTX 4090, `card1` = host monitors (`auto` picks `renderD128`). DGX Spark (arm64)
  `renderD128` = NVIDIA GB10 (`auto` passes nothing).

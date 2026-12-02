# X11 Desktop & Distro Specifics

Per-desktop quirks for the existing X11 desktop stages in `container/<desktop>/Containerfile`
(for Wayland desktops `labwc`, `hyprland`, and `gnomewl`, see the `wayland-desktops` skill):

- **Ubuntu `lxqt`**: needs `breeze-icon-theme`, `libxcb-cursor0`, `lxqt-menu-data`, `openbox`,
  `qt6-svg-plugins` without recommends; includes `featherpad`; drops panel `volume` plugin
  (red X, no audio).
- **Ubuntu `gnome`**: GNOME Flashback (Shell 50 is Wayland-only / needs logind); `vnc-session`
  starts `metacity`, `gnome-flashback`, `gnome-panel` directly; `vnc-logout.desktop` stands in
  for Log Out; `default-layout='gnome-flashback'`, `screensaver=false`. `seahorse` is included
  for keyring inspection.
- **Debian `gnome`**: GNOME 48 X11 Shell with stand-in per-user system `dbus-daemon`
  (`/usr/local/share/vnc-system-bus.conf`), `--disable-acceleration-check`,
  `always-show-log-out=true`, trimmed dash favourites. No `claude-desktop`.
- **Ubuntu `kde`**: Plasma X11 (`plasma-session-x11`, `kwin-x11`), kiosk lock restriction
  (`kdeglobals`, `kscreenlockerrc`), `vnc-desktop-launchers.js` drops Discover.
- **Ubuntu `mate`**: `default-layout='default'` (Ubuntu's `familiar` has missing applets),
  `scrot` for screenshots, build asserts `! command -v mate-screensaver`.
- **Ubuntu `cinnamon`**: `cinnamon2d` software session; `cinnamon-screensaver` removed from
  session components and D-Bus activation deleted.
- **Fedora (`xfce`, `lxqt`)**: named packages (not `@*-desktop` groups),
  `install_weak_deps=False`, `startlxqt` in `lxqt-x11-session`, `xfce-polkit.desktop` removed,
  `featherpad` in `lxqt`.
- **Arch (`openbox`)**: `vnc-session` runs `eval "$(dbus-launch --sh-syntax)"` (Arch's
  `dbus-launch` lacks X11 support); custom Openbox `menu.xml`.

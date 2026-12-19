# Grok agent desktop (`d_target=gnome-grok`)

Cursor editor, xAI's Grok Build CLI installer (`install_cli_grok`), and the xAI Python SDK
(`xai-sdk`) on Ubuntu's GNOME Flashback (with Google Chrome, TigerVNC/noVNC, nested
podman and the CLI installers). Stage `ubuntu` of the [`Containerfile`](Containerfile)
here, built on `vnc-desktop-ubuntu:gnome-2604` and tagged
`vnc-desktop-ubuntu:gnome-grok-2604`. Builds for both amd64 (`linux-x64-deb`) and arm64
(`linux-arm64-deb`).

```bash
source ./env.rc
d_target=gnome-grk d_build              # builds vnc-desktop-ubuntu:gnome-2604 first (gnome-grok also works)
d_select 1; d_target=gnome-grk d_run    # u26-gnome-grk-7551
d_target=gnome-grk d_vnc                # VNC 7551 (needs vncviewer)
d_target=gnome-grk d_novnc              # or noVNC on 6681, in a browser
```

Keep `d_target=gnome-grk` (or `gnome-grok`) on each line (or set it in your shell or
`.env`): the instance's name, home and ports follow it.

| Distro | Target | Container name and home under `$d_dir` | VNC | noVNC |
|--------|--------|----------------------------------------|-----|-------|
| ubuntu | `gnome-grok` | `u26-gnome-grk-<VNC port>` | 7550+N | 6680+N |

Nested (from inside an instance) it prefixes the parent's VNC port: `<parent port>-<that name>`.

## What's in it

- **Cursor editor**: from the Applications menu, or run `cursor`. Installed from Cursor's
  official `.deb` endpoint (`api2.cursor.sh/updates/download/golden/linux-<arch>-deb/cursor/latest`;
  `CURSOR_DEB` build arg overrides the URL).
  - `/usr/local/bin/cursor` (ahead of `/usr/bin` on `PATH`, with Cursor's `.desktop`
    entries patched to point to it) runs `/usr/bin/cursor --no-sandbox --password-store=basic`
    plus conditional `--use-angle=swiftshader` (skipped when overridden or on GPU-backed Wayland).
    Electron's Chromium sandbox cannot start in a rootless container, and
    `--password-store=basic` avoids keyring unlock prompts (secrets are stored unencrypted
    under `~/.config`, protected by the home directory's permissions).
- **xAI Python SDK (`xai-sdk`)**: installed via `uv` into a user-owned `/opt/venv`
  (outside the home volume so the bind mount does not hide it), with `/opt/venv/bin` first
  on `PATH` and `VIRTUAL_ENV=/opt/venv`. Run `python3 -c 'import xai_sdk'` directly, or
  upgrade/add packages without root via `uv pip install -U xai-sdk` (ephemeral until
  rebuilt; pass `--build-arg XAI_SDK_VERSION=X.Y.Z` to pin).
- **Grok Build CLI (`install_cli_grok`)**: inherited from `browser`; runs
  `https://grok.com/product/build/install.sh` into `~/.grok` and `~/.local/bin`
  (`grok`, `agent`, `gork`, `agent-host`, and `cursor-agent` for Cursor's `cursor agent`
  shim). Persists on the home volume and updates itself with `grok update`.
- Everything from GNOME Flashback (`gnome`): see "Desktops" in the main
  [README](../../docs/README.md#desktops). To end the session (and stop the container), use
  **Applications → System Tools → Log Out (stop the container)**.

## Updating

Cursor's built-in updater cannot write `/usr` without root. Rebuild without cache to pick
up a newer Cursor `.deb` or `xai-sdk` release (`d_target=gnome-grok d_build_fresh` or
`d_build --no-cache`, then `d_run`; the home is kept).

## Starting it from a script

Start Cursor with the desktop session's D-Bus environment and stripped ambient caps:

```bash
d_target=gnome-grok d_exec -s -d cursor
```

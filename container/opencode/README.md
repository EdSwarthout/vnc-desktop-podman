# OpenCode agent desktop (`d_target=lxqt-opencode`, `gnome-opencode`)

[OpenCode](https://opencode.ai/product), an open-source AI coding agent, as a desktop
app and a terminal UI, on LXQt (with Google Chrome, TigerVNC/noVNC, nested podman and
the CLI installers). Stages `ubuntu` (the `.deb`) and `fedora` (the `.rpm`) of the
[`Containerfile`](Containerfile) here, built on `vnc-desktop-<distro>:lxqt-<version>` and tagged
`vnc-desktop-<distro>:lxqt-opencode-<version>`. It builds on amd64 and arm64: the desktop
package's URL follows the image's architecture, and `install_cli_opencode` installs a
native arm64 CLI on arm64.

```bash
source ./env.rc
d_target=lxqt-oc d_build                  # builds vnc-desktop-ubuntu:lxqt-2604 first (lxqt-opencode also works)
d_select 1; d_target=lxqt-oc d_run        # u26-lxqt-oc-7151
d_target=lxqt-oc d_vnc                    # VNC 7151 (needs vncviewer)
d_target=lxqt-oc d_novnc                  # or noVNC on 6331, in a browser
d_distro=fedora d_target=lxqt-oc d_run    # Fedora's: f45-lxqt-oc-7151, same ports
```

On Ubuntu it also comes on GNOME Flashback: `d_target=gnome-opencode` (or `gnome-oc`,
built on `vnc-desktop-ubuntu:gnome-2604`, instances `u26-gnome-oc-<VNC port>`). A
multi-arch prebuilt image of `gnome-opencode` is published to GHCR
(`d_target=gnome-opencode d_pull`; see
[Prebuilt images (GHCR)](../../docs/README.md#prebuilt-images-ghcr)).
It has the same ports as `lxqt-opencode`, so run the two on different numbers.

Keep `d_target=lxqt-oc` (or `lxqt-opencode` / `gnome-oc` / `gnome-opencode`) on each line
(or set it in your shell or `.env`): the instance's name, home and ports follow it.

| Distro | Target | Container name and home under `$d_dir` | VNC | noVNC |
|--------|--------|----------------------------------------|-----|-------|
| ubuntu | `lxqt-opencode`, `gnome-opencode` | `u26-<desktop>-oc-<VNC port>` | 7150+N | 6330+N |
| fedora | `lxqt-opencode` | `f45-lxqt-oc-<VNC port>` | 7150+N | 6330+N |

Nested (from inside an instance) it prefixes the parent's VNC port: `<parent port>-<that name>`.

## What's in it

- **OpenCode Desktop**: in the menu under Development, or run `ai.opencode`.
  Installed from opencode.ai's "latest" `.deb` (Ubuntu) or `.rpm` (Fedora); GitHub's
  "latest" release isn't used because it can be an older major version. Since 2.6.4 it
  is a native Rust/Rune client (`/usr/bin/opencode`, falling back to CPU rendering under
  Xvnc, with `libxkbcommon-x11` installed for X11). `/usr/local/bin/ai.opencode` launches
  the desktop app while keeping `opencode` on `PATH` for the terminal UI. (If an older
  Electron package is pinned via `OPENCODE_DEB`/`OPENCODE_RPM`, the wrapper adds
  `--no-sandbox`, `--password-store=basic`, and conditional `--use-angle=swiftshader`.)
- **`opencode`** (the terminal UI and CLI): `/usr/local/bin/opencode` links to the CLI
  bundled with the desktop package (`/usr/share/opencode/opencode-cli` in 2.6.4+, or
  `/opt/OpenCode/resources/opencode-cli` in earlier builds), ahead of `/usr/bin/opencode`
  on `PATH`, so both stay on the same version. On start the desktop app copies that CLI
  into the home (`~/.local/share/rune-opencode.stable/cli/<version>/`, about 260 MB) and
  runs it as its background server (`opencode-cli serve --service`).
- **`install_cli_opencode`**: run it as yourself, like `install_cli_claude`. It installs
  opencode's own build in `~/.opencode/bin` (on the home volume, updates itself) and
  puts that directory first on your PATH in `~/.bashrc`. From the next shell on,
  `opencode` is that copy. Arguments go to opencode's installer, e.g.
  `install_cli_opencode --version 2.3.2`.
- From the base: `fd-find` (`fdfind` on Ubuntu, `fd` on Fedora), `fzf`, `ripgrep`, `git`,
  `gh`, `jq`, `nodejs`/`npm`, `python3`; from the `lxqt` stage: `featherpad`, a GUI text
  editor, to look at and edit what the agent wrote.

## Updating

The image's copy changes only when you rebuild: `d_target=lxqt-opencode d_build_fresh`
(or `gnome-opencode`), or `d_build --no-cache`. The desktop app's own updater can't
install a package without root, so its update offers fail. `install_cli_opencode` gives you a
terminal UI that keeps itself up to date between rebuilds.

## Starting it from a script

Launch the desktop app with the session's D-Bus and display environment:

```bash
d_target=lxqt-oc d_exec -s -d ai.opencode
```

## Settings and data

They are all in the home, so they outlive the container:
- config: `~/.config/opencode/opencode.json`
- the app's data and sessions: `~/.local/share/opencode`
- the desktop app's state, CLI copy, and browser engine: `~/.local/share/rune-opencode.stable` and `~/.local/state/co.anomaly.opencode` (earlier Electron builds used `~/.config/ai.opencode.desktop`)

A new home can use OpenCode's free models. Connect another provider with `/connect`
in the terminal UI, or from the desktop app.

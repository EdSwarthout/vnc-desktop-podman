# Codex agent desktop (`d_target=lxqt-codex`, `gnome-codex`)

The official [ChatGPT desktop app for Linux](https://learn.chatgpt.com/docs/linux/linux-app),
which includes Codex, on LXQt or GNOME with Chrome, TigerVNC/noVNC, nested podman and
the CLI installers. The app is in preview. Container stages use OpenAI's native
packages: Ubuntu and Debian `.deb`, Fedora `.rpm`. Ubuntu and Fedora are on LXQt;
Ubuntu and Debian are on GNOME. The packages support amd64 and arm64.

```bash
source ./env.rc
d_target=lxqt-codex d_build                 # Ubuntu; builds LXQt first
d_select 1; d_target=lxqt-cx d_run          # u26-lxqt-cx-7501
d_target=lxqt-cx d_vnc                     # VNC 7501
d_target=lxqt-cx d_novnc                   # noVNC 6631
d_distro=fedora d_target=lxqt-cx d_run     # f45-lxqt-cx-7501
d_distro=debian d_target=gnome-cx d_run    # d13-gnome-cx-7501
```

Ubuntu GNOME Flashback (`gnome-codex`) and Debian GNOME (`gnome-codex`) use the same
Codex ports, so run them on different instance numbers. A multi-arch prebuilt image of
Ubuntu's `gnome-codex` is published to GHCR (`d_target=gnome-codex d_pull`; see
[Prebuilt images (GHCR)](../../docs/README.md#prebuilt-images-ghcr)). The short form is
`cx`; image tags retain `codex`.

| Distro | Target | Container name and home under `$d_dir` | VNC | noVNC |
|--------|--------|----------------------------------------|-----|-------|
| ubuntu | `lxqt-codex`, `gnome-codex` | `u26-<desktop>-cx-<VNC port>` | 7500+N | 6630+N |
| debian | `gnome-codex` | `d13-gnome-cx-<VNC port>` | 7500+N | 6630+N |
| fedora | `lxqt-codex` | `f45-lxqt-cx-<VNC port>` | 7500+N | 6630+N |

Nested (from inside an instance) it prefixes the parent's VNC port: `<parent port>-<that name>`.

## What's in it

- **ChatGPT desktop app**, with Codex: select it from Development in the desktop menu,
  or run `chatgpt`. The image wraps the packaged launcher with `--no-sandbox` (which
  Electron needs in this rootless container), `--password-store=basic` (so sign-in
  doesn't depend on an unlockable keyring), and conditional `--use-angle=swiftshader`
  (SwiftShader Vulkan WebGL/compositing on Xvnc without GLX/EGL errors). Basic storage
  keeps app secrets in the user's home configuration.
- **`install_cli_codex`** installs the standalone Codex CLI into `~/.local/bin/codex` for
  terminal use. The desktop app also bundles Codex.
- `bubblewrap` is installed for Codex's local command sandbox.
- The base image includes `git`, `gh`, `jq`, `nodejs`/`npm`, Python, `fd-find` (`fdfind`
  on Ubuntu/Debian, `fd` on Fedora), `fzf`, and ripgrep; the LXQt stage adds FeatherPad.

## Updating

The app package changes when the image is rebuilt. Use `d_target=lxqt-codex d_build_fresh`
(or `gnome-codex`) or `d_build --no-cache` to fetch a current package. The desktop package
manager updater cannot install system packages without root. The Codex CLI installed by
`install_cli_codex` is independently managed in the home directory.

## Starting it from a script

Launch the desktop app with the session's D-Bus and display environment:

```bash
d_target=lxqt-cx d_exec -s -d chatgpt
```

The official preview packages cover Ubuntu, Debian and Fedora on amd64 and arm64. The
current compatibility page lists Fedora 43/44; this project's Fedora base is 45, so
that stage is outside the version list OpenAI currently documents. The official Arch
installer configures a package repository by running a full system upgrade, so this
project does not use it in an image build.

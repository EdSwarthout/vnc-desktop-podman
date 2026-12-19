---
name: add-agent-desktop
description: >-
  Checklist and procedure for adding an AI agent desktop (<desktop>-<agent>, e.g.
  lxqt-opencode, gnome-antigravity, gnome-claude) or extending an existing agent desktop
  to another distro or desktop in vnc-desktop-podman. Use when packaging Electron/GUI
  agent apps, SDK venvs, keyrings, or wiring agent desktop ports and docs.
---

# Adding an Agent Desktop

Agent desktops are Layer 3 images built on top of a distro's desktop stage
(`BASE=localhost/vnc-desktop-<distro>:<desktop>[-<version>]`), named `<desktop>-<agent>`.
For packaging notes on existing agents (`opencode`, `antigravity`, `claude`,
`codex`), read `references/existing-agents.md`.

## Procedure

1. **Create or extend `container/<agent>/Containerfile`:**
   - Default `ARG BASE=localhost/vnc-desktop-<distro>:<desktop>[-<version>]` and a header
     comment listing stages.
   - Declare `ARG USERID`, `ARG USER_UID`, `ARG USER_GID` in each stage to avoid unconsumed
     build-arg warnings.
   - If installation is distro-independent (no package manager, e.g. tarball + PyPI), use a
     single shared stage `FROM ${BASE} AS app` and alias distros with `FROM app AS ubuntu`,
     `FROM app AS fedora` (see `container/antigravity/Containerfile`).
   - If `.deb` vs `.rpm` differ but post-install setup is identical, factor post-install
     into a shared script (see `container/opencode/setup-opencode.sh`) and add a `!` entry
     to `.containerignore`.
   - Keep builds **architecture-neutral** (amd64 + arm64): use `dpkg --print-architecture`
     for `.deb` URLs and `uname -m` for `.rpm`/tarball URLs.
   - For tarball installs without a package manager, verify runtime libraries at build time
     with `ldd` (fail the build on any `not found`).

2. **Containerize the GUI app (Electron / keyring / sandbox / ANGLE):**
   - Electron/Chromium apps need `--no-sandbox` inside rootless containers, plus conditional
     `--use-angle=swiftshader` (keeps GaneshGL compositing and WebGL 2 via bundled SwiftShader
     Vulkan without Xvnc GLX/EGL vsync errors; skip when `--use-angle=*`/`--use-gl=*`/`--disable-gpu`
     is passed or when `WAYLAND_DISPLAY` has an openable non-NVIDIA `/dev/dri/renderD*` node).
     Install a wrapper in `/usr/local/bin/<app>` (ahead of `/usr/bin` on `PATH`) and point all
     `/usr/share/applications/*.desktop` `Exec=` lines at it, paired with `grep -q` build
     assertions so upstream path changes fail the build.
   - Secrets/keyring (the container user has no password):
     - Prefer `--password-store=basic` when supported (stores secrets in `~/.config`, works
       on desktops without a keyring daemon like LXQt).
     - If the app requires `gnome-keyring` (like `claude-desktop`), seed a passwordless
       plaintext keyring on first launch in the wrapper when
       `~/.local/share/keyrings/default` is absent, and document that secrets are
       unencrypted on disk.
   - If the app includes a Python SDK or tool venv, put `uv` in `/opt/uv` and the venv in
     `/opt/venv` (outside the home volume so the bind mount doesn't hide it), owned by
     `"${USERID}:$(id -gn "${USERID}")"`, with `/opt/venv/bin:/opt/uv/bin` first on `PATH`
     and `VIRTUAL_ENV=/opt/venv`.
   - End the stage with `USER ${USERID}`.

3. **Wire into `env.rc` (prefer self-contained `container/<agent>/env.rc`):**
   - For new agent layers, follow the `self-contained-layer` skill: put the table extensions
     (`d_agents`, `d_agent_abbrs`/`d_agent_fulls`, `d_vnc_ports0`/`d_novnc_ports0`,
     `d_targets_<distro>`, `d_descs`) and any function wrappers in `container/<agent>/env.rc`,
     sourced by one line at the end of top-level `env.rc`, and add it to `tests/shellcheck.sh`.
   - Allocate a dedicated VNC / noVNC port base pair (unused 50-port block; avoid 7100/6280
     used by `omarchy`; see `runtime-and-env` skill for allocated bases). Ports belong to
     the agent layer (shared across desktops and distros for that agent).
   - If publishing prebuilt multi-arch images to GHCR, wire the Ubuntu `gnome-<agent>`
     target into `.github/workflows/release-images.yml`.

4. **Update documentation:**
   - Create/update `container/<agent>/README.md` covering build/run commands, GHCR `d_pull`
     (if published), targets/ports table, what's included, sandbox/keyring tradeoffs,
     updating (`d_build_fresh` / `--no-cache`), and starting from scripts (`d_exec -s -d`).
   - Update the user guide `docs/README.md`: intro, file table, Images table, Agent desktops table,
     Prebuilt images (if published), `d_all` list, and Day-to-day section.
   - Update the overview `README.md` ("Agent desktops, ready to go" list),
     `.github/mkdocs.yml` (`nav` → `Agent Desktops`, for the GitHub Pages sidebar TOC), and
     `docs/Advantages-article.md`.
   - Update `AGENTS.md`'s intro list of agent desktops (target and distros), the port
     table in the `runtime-and-env` skill, and `references/existing-agents.md`.

## Validation
- `bash tests/shellcheck.sh`, `bash tests/test_env.sh` and `bash tests/doc_paths.sh` pass.
- `[d_distro=<distro>] d_test N <desktop>-<agent>` passes (`0 failed`), with zero
  unconsumed build-arg warnings.
- Verify the app actually launches on the desktop via `d_exec -s -d <app>` (with
  `d_test_keep=1`), capture a screenshot with `tests/screenshot.sh`, and inspect the PNG.
- Verify any bundled CLI or Python SDK imports cleanly inside the running container.

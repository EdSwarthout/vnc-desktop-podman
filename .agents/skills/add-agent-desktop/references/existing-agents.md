# Existing Agent Desktops Reference

Packaging notes for existing agent desktops under `container/<agent>/`:

- **`opencode`** (`lxqt-opencode`, `gnome-opencode`; Ubuntu, Fedora):
  Electron `.deb`/`.rpm` from `opencode.ai`'s "latest" URL (not GitHub); shared
  `setup-opencode.sh` installs `/usr/local/bin/ai.opencode` (`--no-sandbox
  --password-store=basic`), patches `.desktop` files, symlinks `opencode` to
  `/opt/OpenCode/resources/opencode-cli`. App copies CLI (~240 MB) to
  `~/.config/ai.opencode.desktop/cli/<ver>/` on start; updater can't run without root.
- **`antigravity`** (`lxqt-antigravity`, `gnome-antigravity`; Ubuntu, Fedora):
  Shared `app` stage (tarball from hub updater `/releases` JSON,
  `ANTIGRAVITY_VERSION`/`ANTIGRAVITY_TGZ` override, `linux-x64`/`linux-arm`, `ldd` check,
  wrapper + `antigravity.desktop`, Python SDK `google-antigravity` in user-owned `/opt/venv`
  with `uv` in `/opt/uv`); `ubuntu` and `fedora` are `FROM app`.
- **`antigravity_IDE`** (`gnome-antigravity_IDE` / `gnome-agyide`; Ubuntu):
  Self-contained layer (`container/antigravity_IDE/{Containerfile,env.rc,README.md}`).
  Wraps `_d_distro` to build `ubuntu` on top of `<desktop>-antigravity`, adding legacy
  Antigravity IDE from Google's `antigravity-debian` apt repo wrapped as
  `/usr/local/bin/antigravity-ide` + `antigravity-ide.desktop` while preserving the App's
  `antigravity` and `.desktop`. Historical reference only (APT/RPM repos are legacy 1.x).
- **`claude`** (`gnome-claude`; Ubuntu on `gnome` only, beta):
  Anthropic apt repo + `gnome-keyring` + wrapper seeding a passwordless plaintext keyring
  when `~/.local/share/keyrings/default` is absent.
- **`codex`** (`lxqt-codex`, `gnome-codex`; Ubuntu, Debian, Fedora):
  `ubuntu`/`debian` `.deb` and `fedora` `.rpm` stages for OpenAI's ChatGPT desktop app with
  Codex (preview); shared `setup-chatgpt.sh` wraps Electron for rootless use. `install_codex`
  in `cli-installers/` installs the standalone Codex CLI.

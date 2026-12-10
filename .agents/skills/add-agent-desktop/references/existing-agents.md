# Existing Agent Desktops Reference

Packaging notes for existing agent desktops under `container/<agent>/`:

- **`opencode`** (`lxqt-opencode`, `gnome-opencode`; Ubuntu, Fedora):
  Electron `.deb`/`.rpm` from `opencode.ai`'s "latest" URL (not GitHub); shared
  `setup-opencode.sh` installs `/usr/local/bin/ai.opencode` (`--no-sandbox
  --password-store=basic` + conditional `--use-angle=swiftshader`), patches `.desktop` files, symlinks `opencode` to
  `/opt/OpenCode/resources/opencode-cli`. App copies CLI (~240 MB) to
  `~/.config/ai.opencode.desktop/cli/<ver>/` on start; updater can't run without root.
- **`antigravity`** (`lxqt-antigravity`, `gnome-antigravity`; Ubuntu, `nvpt`, `nvjax`, `nvcdl`; plus Fedora `lxqt-antigravity`):
  Shared `app-bin` stage (tarball from hub updater `/releases` JSON,
  `ANTIGRAVITY_VERSION`/`ANTIGRAVITY_TGZ` override, `linux-x64`/`linux-arm`, `ldd` check,
  wrapper with `--no-sandbox --password-store=basic` + conditional `--use-angle=swiftshader`, and `antigravity.desktop`); `app` stage (Ubuntu, Fedora) creates an isolated
  `/opt/venv` reusing `/opt/uv/bin/uv` from `base`; `app-ngc` stage (`nvpt`, `nvjax`,
  `nvcdl`) creates `/opt/venv` with `--system-site-packages` (and `-c /etc/pip/constraint.txt`
  where present) so NGC's PyTorch/JAX/CuPy CUDA stacks remain importable alongside
  `google-antigravity`.
- **`claude`** (`gnome-claude`; Ubuntu on `gnome` only, beta):
  Anthropic apt repo + `gnome-keyring` + wrapper seeding a passwordless plaintext keyring
  when `~/.local/share/keyrings/default` is absent (plus conditional `--use-angle=swiftshader`).
- **`codex`** (`lxqt-codex`, `gnome-codex`; Ubuntu, Debian, Fedora):
  `ubuntu`/`debian` `.deb` and `fedora` `.rpm` stages for OpenAI's ChatGPT desktop app with
  Codex (preview); shared `setup-chatgpt.sh` wraps Electron for rootless use (`--no-sandbox --password-store=basic` + conditional `--use-angle=swiftshader`). `install_codex`
  in `cli-installers/` installs the standalone Codex CLI.
- **`grok`** (`gnome-grok`; Ubuntu on `gnome`, self-contained `container/grok/env.rc`):
  Cursor editor `.deb` (`linux-x64-deb` / `linux-arm64-deb` via `api2.cursor.sh`, wrapped by
  `setup-cursor.sh` with `--no-sandbox --password-store=basic` + conditional `--use-angle=swiftshader`) plus Python `xai-sdk` in
  user-owned `/opt/venv` via `uv`. `install_grok` in `cli-installers/` runs
  `https://grok.com/product/build/install.sh` (unified `agent-host` + `cursor-agent` link).

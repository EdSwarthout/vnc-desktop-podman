# Review: `de208647e..9986c9a` (pods, Open WebUI Tether & Open Terminal, `XAUTHORITY`, `desktop-chrome`)

Reviewer: Antigravity (Gemini 4 Neon), 2026-12-16.

The review covers seven commits: 16 files, +691/−24.

| Commit | Summary |
|---|---|
| `4f9971b` | feat: add podman pod support (`d_pod`) |
| `b472f19` | feat: add `install_tether_desktop` (Open WebUI Tether) |
| `0b8321b` | feat: allow `d_select N` in `.env` |
| `c08dd56` | fix: give the X session a real cookie in `XAUTHORITY` |
| `be93406` | feat: add `install_open_terminal` (Open Terminal bare metal in the desktop) |
| `6d15a1c` | feat: add `install_open_terminal --no-desktop` |
| `9986c9a` | feat: add `desktop-chrome` skill to drive Chrome from Open WebUI |

## Checks

- `bash tests/shellcheck.sh`: 48 bash + 5 sh scripts, 0 warnings.
- `bash tests/test_env.sh`: 0 failed.
- `bash tests/doc_paths.sh`: 181 paths + 117 links checked, 0 missing.

## Findings

### 1. Stale PID file in `$HOME` can block autostart or kill unrelated processes (bug)

File: `container/cli-installers/install_open_terminal` (`open-terminal-desktop`).

`open-terminal-desktop` stored its PID in `$HOME/.local/state/open-terminal/server.pid` (on the persistent home volume) and `_running` checked only `kill -0 "$pid"`. Because container PID namespaces start low and reuse PIDs across restarts or shared homes, a stale PID commonly matches an active desktop process (such as `Xvnc`, `websockify`, or the window manager), causing `--start` (`--autostart`) to skip startup and `--stop` to kill that unrelated process.

**Fix:** move the PID file to tmpfs (`/tmp/open-terminal-desktop.pid`) and verify `/proc/$pid/cmdline` matches `open-terminal` in `_running`.

### 2. `open-terminal-desktop` ignored `/tmp/.Xauthority` from `d_exec` / `d_ssh` (bug)

File: `container/cli-installers/install_open_terminal` (`open-terminal-desktop`).

`container/vncserver-wrapper` writes the session's real MIT cookie to `/tmp/.Xauthority` and starts Xvnc with `-auth /tmp/.Xauthority -ac`. When launched from `d_exec` or `d_ssh` (`DISPLAY=:1` set, `XAUTHORITY` unset), `open-terminal-desktop` generated a different cookie in `/tmp/.Xauthority-open-terminal` instead of reusing `/tmp/.Xauthority`, and ran X11/xauth setup even for `--stop` and `--key`.

**Fix:** prefer `/tmp/.Xauthority` when readable before falling back to `/tmp/.Xauthority-open-terminal`, and run X11 setup only on `--start` and foreground start.

### 3. `d_pod_ports` with a bare container port and `d_bind` produced invalid `-p` syntax (bug)

File: `container/pod/env.rc` (`_d_run_net_pod`).

`d_pod_ports=(8080)` with `d_bind=127.0.0.1` generated `-p 127.0.0.1:8080`, which Podman rejects (`ip::containerPort` is required when binding an address with an ephemeral host port).

**Fix:** split the bare-port branch in `_d_run_net_pod` to emit `${bind:+${bind}:}$o` (`127.0.0.1::8080`), keeping `${bind}$o` for `HOST:CONTAINER`.

### 4. `install_tether_desktop` failed on Fedora without `ar` or `bsdtar` (bug)

File: `container/cli-installers/install_tether_desktop`.

Unlike `install_claude_desktop`, `install_codex_desktop`, `install_cursor_desktop`, and `install_opencode_desktop`, `install_tether_desktop` fell back to `ar x` when `dpkg-deb` and `bsdtar` were missing, which fails on Fedora images without `binutils`.

**Fix:** use the same `extract_deb()` helper (`dpkg-deb` -> `bsdtar` -> inline `python3` ar extractor) as the other `.deb` installers.

### 5. `d_pod_create` left plaintext `passwd.init` on disk for a fresh home (bug)

Files: `env.rc` (`d_run`), `container/pod/env.rc` (`_d_run_net_pod`, `d_pod_create`).

Because `d_pod_create` delegated to `_d_pod_create_only=1 d_run`, `d_run` created `$d_home` and wrote the plaintext VNC password to `$d_home/.config/tigervnc/passwd.init` before `_d_run_net` returned `3` without starting a container to consume it. In addition, when the pod already existed, `_d_run_net_pod` returned early before checking ports or second-desktop conflicts.

**Fix:** move `mkdir -p "$d_home"`, `_d_vnc_password`, and `_d_novnc_cert` in `d_run` after `_d_run_net || return`, and run the port/second-desktop checks before returning `3` for an existing pod in `d_pod_create`.

### 6. Minor cleanups and compatibility notes

- **`d_pod_rm` under `set -euo pipefail` and `_d_info_pod` formatting** (`container/pod/env.rc`): `grep -v -- '-infra$'` exited `1` when a pod held only its infra container, `podman pod rm` inside the retry loop lacked `|| true`, `--shm-size` parsing lacked a bounds check, and `_d_info_pod` printed a trailing comma when a pod had no published ports. **Fix:** replaced `grep -v` with `awk` (rendering `none` when empty), added `|| true` to the retry `podman pod rm`, guarded `--shm-size` bounds, and omitted the trailing comma when `_d_pod_ports` is empty.
- **`chrome.sh` error reporting** (`container/chrome/skills/desktop-chrome/scripts/chrome.sh`): `chrome-devtools start` redirected stderr to `/dev/null`, hiding startup failures, and `stop|status` ran before checking `command -v chrome-devtools`. **Fix:** check `chrome-devtools` before `stop|status`, and include captured `chrome-devtools start` output in the error message on failure.
- **`open-terminal-desktop` stdin & TOML parsing** (`container/cli-installers/install_open_terminal`): `--start` now closes stdin (`</dev/null`), and the `sed` patterns for `api_key` and `port` ignore trailing inline TOML comments.
- **`install_tether_desktop` GPU flag consistency** (`container/cli-installers/install_tether_desktop`): updated the `tether` wrapper to match `install_codex_desktop`, honoring `--use-angle=*` / `--use-gl=*` / `--disable-gpu` and skipping `--use-angle=swiftshader` on Wayland with a non-NVIDIA render node.
- **`d_pod` compatibility notes (open):**
  - `d_run_opts` carrying `--userns=...` or `--network=...` (such as `--network=pasta:...`) is passed through by `_d_run_net_pod`, which `podman run --pod` rejects.
  - `PODMAN_USERNS=keep-id` + `--pod` was verified on Podman 5.7; Podman 4.9 hosts (such as Ubuntu 24.04) should be checked separately before relying on `d_pod` there.

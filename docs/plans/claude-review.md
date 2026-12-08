# Review: `v1..agy_plan` (Wave 1A shared homes, Wave 1B nested image helpers)

Reviewer: Claude Code (Claude Opus 5.5), 2026-12-07.

The review covers four commits: 26 files, +1723/−78.

| Commit | Summary |
|---|---|
| `a1c5d47` | feat: add `vnc-podman-sock` and nested Podman image/remote helpers (`container/nested-mix/`) |
| `a5a21f3` | feat: add sequential shared and custom homes (`d_home_name`, `d_home_dir`) |
| `57fb35f` | docs: lock design decisions across project plans in `docs/plans/` |
| `2319684` | docs: add roadmap and engineering plans under `docs/plans/` |

## Checks

- `bash tests/shellcheck.sh`: 32 bash + 5 sh scripts, 0 warnings.
- `bash tests/test_env.sh`: 0 failed.
- `bash tests/doc_paths.sh`: 166 paths and 94 links checked, 0 missing.
- The invariants hold. `container/vnc-podman-sock` has a `.containerignore` entry and is listed in
  `tests/shellcheck.sh`. No secrets are printed, there's no general root, and no literal user names.

## Findings

### 1. The VNC password can end up different on X11 and Wayland (bug)

Files: `container/start.sh` (the credential block) and `env.rc` (`_d_vnc_password`).

Say a home already has `passwd`, you boot it on a Wayland or gnomewl desktop, and `VNC_PASSWORD`
in `.env` has changed since that home was created. `d_run` writes the new password to
`passwd.init`. `start.sh` then writes `passwd.plain` or `rdp-pass` from the new password, because
those files were missing, but keeps the old `passwd`. The same shared home then has one password
for X11 desktops and another for Wayland/RDP.

**Fix:** whenever `start.sh` gets a password (from `passwd.init` or `$VNC_PASSWORD`), it rewrites
every credential file that applies, so all of them stay in step.

### 2. `d_podman_remote` over Dropbear hasn't been tested end to end (risk; since tested, works)

File: `container/nested-mix/env.rc`.

A remote Podman connection to `ssh://user@127.0.0.1:<port>/tmp/runtime-<uid>/podman/podman.sock`
needs the SSH server to forward Unix sockets (`direct-streamlocal`). It also needs the instance's
host key in `known_hosts`. The tests stub out `podman`, so neither part has been checked. It needs
a real run against a `d_ssh=1` instance before the docs describe it as working.

### 3. One code path skips the "home already in use" check (bug)

File: `container/nested-mix/env.rc`, `_d_nmix_exec` case 1 (a stopped container).

When the target is a stopped container, `_d_nmix_exec` starts a throwaway container on that
container's home. It doesn't check whether another *running* container already mounts the same
shared home. The raw-directory path (case 2) does check. Two podman processes could then write the
same nested storage at once.

**Fix:** look for a running container that mounts the home (one shared helper for both cases), and
if there is one, run the command inside it with `podman exec`.

### 4. Switching NGC images to `storage-cni` hides existing nested images (docs)

File: `container/nvidia/Containerfile`.

Nested images that existing NGC homes already pulled won't show up after a rebuild, though they
still take disk space under `~/.local/share/containers/storage`. The project needs no legacy
compatibility, so this is acceptable, but the docs should say so. The new
`/etc/containers/storage.conf` also replaces the packaged defaults completely. That's fine today,
since Ubuntu 24.04 ships its defaults under `/usr/share/containers`.

**Fix:** document it in `docs/README.md` and the `nvidia-ngc` skill.

### 5. The `XAUTHORITY` move is safe as written (note)

File: `container/vncserver-wrapper`.

Xvnc runs with `-rfbauth` and no `-auth`, so moving the cookie to `/tmp/.Xauthority` breaks
nothing today. `d_exec -s` copies `XAUTHORITY` from the session. A plain `podman exec` or an SSH
login won't have it set, which only matters if cookie authentication is ever turned on.

### 6. Minor

- **6a (bug):** `_d_port_used` scans the folder that holds the homes for any name ending in
  `-<port>`. A shared home named `home-foo-6901` would make port 6901 look taken.
  **Fix:** skip `home-*` names.
- **6b (docs):** shared homes live under each distro's own folder (`d_homes0[distro]`).
  `d_home_name=work` only gives one home shared across distros when no distro has its own
  `d_homes0` entry. **Fix:** say so in `docs/README.md`.

## Confirmed working

- The home lock: `start.sh` takes an exclusive `flock` and closes it in every background child
  (`9>&-`). The base stage's `exec sleep` keeps holding it, and `_d_home_holder` reads it from the
  host.
- `d_rm` keeps shared and custom homes unless you pass `--rm-home`. It never deletes a home that
  another container (running or stopped) still mounts.
- `d_test` and `d_screenshots` reset `d_home_name` and `d_home_dir`, so they always use a fresh
  throwaway home.

## Follow-up status

Findings 1, 3, 4, 6a and 6b are fixed in the commit after this review. Finding 5 needs no
change.

Finding 2 was tested on 2026-12-07, nested, with a freshly built Ubuntu `base` started with
`d_ssh=1` and `d_ssh_enroll`, and the Podman 5.7 client:

- Dropbear 2025.89 forwards the Unix socket, and podman accepted the host key from
  `known_hosts`. `d_podman_remote add` registered the connection.
- `podman --connection <name> info`, `images`, `load` (from `podman save`) and `run` all
  worked; `d_img_list_in` saw the same loaded image.
- Running `d_podman_remote add` again replaces the connection cleanly, and `rm` / `ls` work.
- After `podman restart` of the instance the connection fails (`connect failed (No such file
  or directory)`): the socket is on tmpfs `/tmp`. Running `d_podman_remote add` again fixes it.
  Since fixed: with `d_ssh=1`, `d_run` passes `VNC_PODMAN_SOCK=1` and `start.sh` starts the
  socket at every boot (`d_podman_sock=0` turns this off).
- The first connection added becomes podman's default. Plain `podman` still uses the local
  engine; only `--remote`, `podman-remote` and Podman Desktop follow it. Documented.

---

# Review: plan decisions (`2319684` original → `57fb35f` locked)

Reviewer: Claude Code (Claude Opus 5.5), 2026-12-07.

This compares the original plans (`2319684`) with the locked decisions (`57fb35f`) and tests the
assumptions they rely on. Most locked choices are good simplifications. Two hotkey-plan steps rest
on false assumptions. Plan 05's private networks work, but only with an internal network. The
riskiest work is scheduled too early.

## Assumptions checked (nested, 2026-12-07)

| Plan assumption | Result |
|---|---|
| 01: `d_vnc` passes `-PassSystemKeys=1` | **False.** TigerVNC 1.15 has no such option and exits with `Unrecognized option '-PassSystemKeys=1'`. Only `FullscreenSystemKeys` exists. |
| 01: noVNC's Fullscreen button turns on Keyboard Lock | **False.** noVNC 1.6.0 only calls `requestFullscreen()` and never calls `navigator.keyboard.lock()`. Fullscreen alone doesn't capture `Ctrl+W`, `Alt+Tab` and the like. |
| 02: "fallback-decode the 8-char `passwd`" on Wayland | Already in place: `container/vnc-wayland` decodes `passwd` when `passwd.plain` is missing. |
| 05: `d_net=isolated` via `--network=pasta:…` | **Doesn't block traffic out.** With `pasta:--no-map-gw`, inbound worked but an outbound HTTPS request still succeeded (301). |
| 05: a rootless `--internal` network can still publish ports | **Works** (Podman 5.7): `127.0.0.1:18080` answered 200 and outbound requests failed (`curl` exit 7). Not yet tested: traffic to the host's LAN. |

## Suggestions by plan

### 01 Hotkeys

Limiting the plan to transport fixes is the right call.

- Remove `-PassSystemKeys` and pass `-FullscreenSystemKeys=1`. Test every option in
  `d_vnc_opts` against `vncviewer`, since one unknown option makes it exit.
- Keyboard Lock needs real code: a small patch to noVNC that calls `navigator.keyboard.lock()`
  when entering fullscreen. Document that this works in Chromium only; Firefox doesn't support it.
- Do the `gnomewl` chord bug (`+grab-keyboard`) first. It's a known bug and a small fix; the
  F8/F9 menu-key split is the other quick win.

### 02 Shared homes and unified images

- Sequential-only sharing (dropping concurrent mode) is a good call.
- Bring back the dropped `d_workspace` idea: bind-mount only `~/Projects` into several
  *running* instances at once. That covers "two agents working on one repo" without breaking the
  one-container-per-home rule.
- Put the dropped caveats back into `docs/README.md`:
  - `uv` venvs and native Node modules built on Ubuntu 26.04 fail on NGC 24.04 (older glibc).
  - LXQt settings don't carry back cleanly from Qt6 to Qt5.
  - dconf settings (GTK theme, icons) are shared across GNOME, MATE and Cinnamon.
- New risk: Arch's Podman version moves ahead of Ubuntu's. A newer Podman may upgrade the
  shared nested-storage database so an older one can't read it. Test Arch followed by Ubuntu on
  one home, and if it breaks, separate storage by Podman version.
- **Defer the unified `desktops` image.** Shared homes already give most of its value:
  `d_home_name=work d_target=kde d_run` switches desktops on the same home today. Its costs:
  - Cleaning up autostart entries and D-Bus services when six desktops share one image is
    open-ended work.
  - The image would be roughly 7–9 GB.
  - Live switching would loop inside `start.sh`, tangling the `wait -n` and home-lock logic.
  - If it's still wanted, prototype with only `lxqt` and `xfce` first.
- For the `$HOME` GUI installers, start with `install_podman_desktop` and Antigravity. Claude
  Desktop depends on keyring setup baked into its image, and arm64 builds vary by app.

### 03 Dashboard

- Opening noVNC in normal browser tabs instead of iframes is correct; it's also the only place
  Keyboard Lock can work.
- Don't parse `d_info` text in `bridge.sh`. Add JSON output to `env.rc` (for example
  `d_info --json` and `d_ls --json`) with tests; CLI users benefit too.
- For auto-commit, run the existing `d_commit_watch` instead of reimplementing it in Python, to
  keep one source of truth.
- FastAPI via `uv` downloads packages on first run. Add `exclude-newer` (or pinned versions) to
  the script so builds are reproducible.
- Phase 1 should be read-only inventory plus launchers; build the dependency graph last.

### 04 Nested and Podman Desktop

- Replacing `d_promote_nested` with `d_home_dir` is a good change.
- The original plan claimed `podman image scp` sends only changed layers. That's wrong: it does a
  full save and load. The locked plan dropped the claim; keep it out.
- Update the plan text to match what was built:
  - The socket now starts at boot when `d_ssh=1` (`d_podman_sock=0` turns it off), so idle cost
    is no longer zero.
  - The script is `container/vnc-podman-sock`, not `container/podman-sock`.
  - The NGC storage switch uses `/etc/containers/storage.conf`, not `CONTAINERS_STORAGE_CONF`.

### 05 Networking and OpenShell

- Build `isolated`, `priv` and `enclave` on `--internal` and plain bridge networks, and drop the
  pasta wording. Add a test that traffic to the host's LAN is also blocked.
- The OpenShell plan promises more than it can deliver:
  - Many Node CLIs and Electron apps ignore `HTTPS_PROXY`, so with outbound traffic blocked
    they'll simply fail rather than be governed.
  - Agents that log in with OAuth or a subscription (Claude, Codex) keep tokens in `$HOME`,
    which credential brokering can't hide.
  - OpenShell's supervisor expects to manage its own workload containers, not wrap an existing
    one.
- Keep OpenShell as a research spike for now. A simpler middle step: `d_net=isolated` plus an
  allowlist proxy sidecar on the same internal network.

## Across all plans

- `docs/plans/README.md` still says "Ready for Wave 1 implementation", though 1A and 1B are
  done. Mark what's built and correct the text that drifted (listed under 04 above).
- Label which checks only work on a real host (GPU, NFS, OpenShell, LAN egress) and which can
  run nested.
- Suggested order:
  1. Hotkeys: `gnomewl` chord fix and `d_vnc` options.
  2. Private networks (feasibility now confirmed).
  3. JSON output in `env.rc`, then the dashboard.
  4. GUI installers.
  5. Unified `desktops` image and OpenShell, only if the earlier work shows a need.

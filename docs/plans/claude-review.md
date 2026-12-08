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

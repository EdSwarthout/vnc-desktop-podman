---
name: add-user-sshd
description: >-
  Checklist and traps for running an SSH server (Dropbear, or OpenSSH's sshd) as the
  unprivileged container user (no root, no systemd, no PAM) in a vnc-desktop-podman image,
  and for the host-side helpers (d_ssh, d_ssh_enroll, port publishing). Use when adding
  SSH to a new distro, desktop or layer, changing container/sshd or a distro's base
  stage SSH setup, or debugging SSH logins, keys, known_hosts, scp/sftp, PATH or a
  missing environment in SSH sessions.
---

# Adding a user SSH server

The reference implementation is `container/sshd/`: Dropbear in every distro's `base`
stage (`container/{deb,fedora,archlinux}/Containerfile`), so in every stage, desktop,
agent desktop and `devtools`, including the headless `base`, where SSH is the way in.
It has:
- `sshd-setup`: build time, as root, after the packages, the same on every distro (see
  Procedure);
- `session-env.sh`: puts the container's `PATH` back in SSH sessions (see below);
- `sshd-start.sh`: `base`'s `CMD`, inherited by every later stage (host key, restart
  loop, then `start.sh`);
- `env.rc`: `d_ssh_distros`, `d_ssh_offset`, the `d_run` wrapper, `d_ssh`,
  `d_ssh_enroll`.

Copy from it; don't reinvent it. Follow the self-contained layer rule in AGENTS.md: SSH
setup lives in `container/<name>/`, not in the shared `start.sh` or the top-level
`env.rc` functions.

**Put it in `base`**: Dropbear is ~0.7 MB and changes rarely, so it belongs with the other
shared tools in `base`'s package list, below layers that change often (Chrome in
`browser`). A server that is only in a later stage needs that stage's `CMD` instead, and
`_d_ssh_port` would have to exclude the earlier stages.

## How it works (and why)

- **The server runs as the container user, not root.** There's no general root in the
  container and no systemd. A non-root Dropbear (or sshd) can log in only that same
  user, which is what we want.
- **Port 2222, not 22.** A non-root process can't bind below 1024. `d_run` publishes
  `<VNC port + d_ssh_offset>:2222` on `d_bind`, only with `d_ssh=1` (plus
  `-e VNC_PODMAN_SOCK=1`, unless `d_podman_sock=0`: `start.sh` then starts
  `vnc-podman-sock` at boot for `d_podman_remote`). Keying on the VNC
  port keeps it unique per instance: agent images share a distro with the plain
  desktops, so a per-distro base would collide (`u26-lxqt-6901` and `u26-lxqt-oc-7151`
  are both instance 1).
- **Keys only, no root.** No PAM (it would need `/etc/shadow`) and the user has no
  password anyway. Dropbear: `-s` (no password logins), `-g` (none for root), `-w` (no
  root at all). Keys are in `~/.ssh/authorized_keys` (`d_ssh_enroll`).
- **The host key is made on first boot in the home** (`~/.config/vnc-desktop/sshd/`,
  `umask 077`; Dropbear: `dropbearkey -t ed25519 -f <key>`, passed with `-r <key>`). No
  host keys are baked into the image: every instance would share one, and the user
  couldn't read root's anyway. A key kept in the home survives rebuilds. A new home means
  a new key, so `d_ssh_enroll` forgets the old one.
- **Strip ambient caps before starting the server.** `--cap-add=NET_RAW` gives the user
  ambient caps, and everything run over SSH would inherit them (bwrap refuses to run).
  Do it the way `start.sh` does: re-exec under `setpriv --inh-caps=-all
  --ambient-caps=-all` when `/proc/self/status` `CapAmb` isn't zero.
- **Run it in the foreground with logs to podman logs** (Dropbear `-F -E`) inside a
  restart loop that gives up after 5 exits within 10 s. Start it as a background
  subshell, then `exec /usr/local/bin/start.sh "$@"`. That way it ends with the
  container, and an SSH failure never takes the desktop down.
- **The session environment.** SSH servers start sessions with a bare environment, unlike
  `podman exec`, which inherits the container's. Sessions need at least `D_NAME` (the
  `start.sh` prompt line, nested instance names) and `container` (without it `env.rc`
  thinks it's on the host and `d_build`/`d_run` would target the wrong podman).
  Dropbear's `-e` passes its own environment on, as `podman exec` does; `sshd-start.sh`
  unsets `VNC_PASSWORD` first (only a plain `podman run -e` would set it).
- **`PATH` is the exception**: Dropbear sets its compiled-in user `PATH` even with `-e`, and
  that differs per distro: Debian/Ubuntu `/usr/local/bin:/usr/bin:/bin:/usr/local/games:
  /usr/games`, Fedora only `/usr/bin:/bin` (no `/usr/local/bin`: `vnc-pkg`, the CLI
  installers, the Chrome wrapper). Read it with `grep -aoE '/usr/[a-z/]*bin:[a-z/:]*'
  $(command -v dropbear)`. So `sshd-start.sh` passes the container's `PATH` as
  `VNC_SSH_PATH`, with `BASH_ENV=/usr/local/share/vnc-sshd/session-env.sh`; that file is
  also `/etc/profile.d/00-vnc-sshd-path.sh`. It sets `PATH=$VNC_SSH_PATH` in `ssh host
  cmd` shells (`bash -c` reads `BASH_ENV`) and in login shells (after `/etc/profile`
  resets `PATH`), then unsets both variables, so it applies once and a script's own
  `PATH` changes reach the shells it starts. It must print nothing (sftp runs through the
  shell). `~/.local/bin` still comes from `~/.bashrc`, so only interactive shells have it.
- **Permissions**: the server refuses keys when the home, `~/.ssh` or `authorized_keys`
  is group- or world-writable, or not owned by the user or root. Dropbear logs it
  (`d_logs`): "/home/ed must be owned by user or root, and not writable by group or
  others", and the client only sees "Permission denied (publickey)" even with the right
  key offered. A home made with umask 002 (775, as on the NFS-backed `d_dir` of the DGX
  Spark hosts) hits this. `d_ssh_enroll` creates `~/.ssh` with `umask 077` and runs
  `chmod go-w` on all three when needed, saying so. Tests with a home of your own should
  try a 775 home too.
- **File copies**: sftp, and OpenSSH 9+'s `scp` (which uses SFTP), need an `sftp-server`
  at Dropbear's compiled-in path, which differs per distro: Debian/Ubuntu
  `/usr/lib/sftp-server` (`openssh-sftp-server` links it), Fedora
  `/usr/libexec/openssh/sftp-server` (only in `openssh-server`), Arch unknown (its build
  file wasn't readable): `sshd-setup` reads the path from the binary and links Arch's
  `/usr/lib/ssh/sftp-server` there if missing. Legacy `scp -O` runs `scp -t` on the
  server: OpenSSH's client `scp` (in every `base`). Debian and Ubuntu have no Dropbear
  `scp` package; Arch's `dropbear-scp` isn't needed.

| | Package(s) | Dropbear | Notes |
|---|---|---|---|
| Ubuntu 26.04, Debian 13 | `dropbear-bin`, `openssh-sftp-server` | 2025.89 | no systemd, ~0.7 MB |
| Fedora 45 | `dropbear`, `openssh-server` | 2026.94 | `dropbear` requires systemd (~24 MB on `base`; `vnc` pulls it in anyway); `openssh-server` only for sftp-server, no keys made (sshd-keygen units never run) |
| Arch | `dropbear` (+ `openssh`) | 2026.94 | glibc, libxcrypt, zlib only; amd64 only; tested from the host on x86_64 (`openbox`) |

## Procedure for a new distro or layer

1. **Package** in the distro's `base` package list (sorted, with its usual cleanup tail),
   see the table. On a new distro, check its Dropbear package in a throwaway container
   for: what it pulls in (`--assumeno`/`--setopt=install_weak_deps=False`, against the
   distro's own `base` list), no host keys generated at install, `-e` support
   (`dropbear -h`), its compiled-in sftp-server path (`grep -aoE
   '/usr/[a-z0-9/]*sftp-server' $(command -v dropbear)`) and which package has a file
   there, and its compiled-in `PATH`. The OpenSSH client is already in `base`.
2. **Setup and check**: right after the package list,
   ```dockerfile
   COPY --chmod=755 container/sshd/sshd-setup container/sshd/session-env.sh /usr/local/share/vnc-sshd/
   RUN /usr/local/share/vnc-sshd/sshd-setup [DISTRO'S SFTP-SERVER]
   ```
   `sshd-setup` reads Dropbear's sftp-server path from the binary (and links the argument
   there if nothing is), checks `scp` and that no host keys are in `/etc/dropbear` or
   `/etc/ssh`, links `session-env.sh` into `/etc/profile.d`, and starts dropbear with
   `sshd-start.sh`'s options on a throwaway key (expects `timeout`'s 124: it stayed up).
3. **Start script**: reuse `container/sshd/sshd-start.sh`: `COPY --chmod=755` it beside
   `start.sh` in `base` (add a `!` line to `.containerignore` if the distro's
   Containerfile is new to it) and make `base`'s `CMD ["/usr/local/bin/sshd-start.sh"]`;
   later stages inherit it. It only runs `start.sh` when `dropbear` is missing. A new
   layer of its own keeps its start script in `container/<name>/` and execs `start.sh`
   the same way.
4. **`env.rc`**: add the distro to `d_ssh_distros` in `container/sshd/env.rc`. Ports need
   nothing more (VNC port + `d_ssh_offset`; check that the new range collides with
   nothing in the `runtime-and-env` skill's port table). Don't define a second `d_ssh` or
   `d_run` wrapper: `_d_ssh_port` decides which targets have the server (now: every
   target of a `d_ssh_distros` distro).
5. **Docs**: `docs/README.md` (the SSH paragraph, quick reference, variables), AGENTS.md
   (intro), the `runtime-and-env` skill (ports), and `d_descs`/`d_desc_distros`.

## OpenSSH instead (notes from an earlier version)

OpenSSH's sshd also works as the user, with its own config (`-f`): `Port 2222`,
`UsePAM no`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`,
`PidFile none` (`/run/sshd.pid` isn't writable), `Subsystem sftp internal-sftp`, run
as `/usr/sbin/sshd -D -e -f <config> -o HostKey=<key>`. Delete the package's
`/etc/ssh/ssh_host_*_key*`, and check the config at build time with `sshd -t` (it needs
a throwaway host key). It has no `-e`: pass the environment with `-o "SetEnv=D_NAME=…
container=…"`. Costs: Ubuntu's `openssh-server` pulls in `systemd` (~26 MB on `browser`)
against Dropbear's ~0.7 MB. Fedora's package may ship `sshd-keygen` units and a
crypto-policies `Include` in `/etc/ssh/sshd_config`; a config of our own doesn't read it.

## Host-side helpers and their traps

- `d_ssh [ARGS]` runs `ssh -p <VNC port + 1000> $d_user@127.0.0.1`. From another machine,
  use the host's name and the same port (the firewall has to allow it).
- **"Connection refused" from the host** with Dropbear running inside (`d_exec ps axf`):
  the instance was started without `d_ssh=1`, so nothing is published. `d_ssh` and
  `d_ssh_enroll` check `podman port <name> 2222/tcp` (it prints `0.0.0.0:7901`, maybe a
  `[::]` line too, or nothing) and say to `d_ssh=1 d_run` (`--replace` keeps the home and
  the enrolled key).
- `d_ssh_enroll [KEY|FILE]` pipes the key into `d_exec -i sh -c '…'`, which appends it
  to `~/.ssh/authorized_keys` once. Any OpenSSH public key line is accepted (Dropbear
  takes ed25519, ECDSA, RSA and `sk-` keys). It then removes `[127.0.0.1]:<port>` and
  `[<hostname>]:<port>` (on the host) from known_hosts.
- **"Permission denied (publickey)" with the port published** has two causes; read
  `d_logs` first (Dropbear says why it refused) and `ssh -v` ("Offering public key: …"):
  - The home or `~/.ssh` is writable by group or others (see Permissions above).
  - The key enrolled isn't one ssh offers. A `Host *` `IdentityFile` with
    `IdentitiesOnly yes` in `~/.ssh/config` makes ssh offer only that key. So
    `d_ssh_enroll`'s default is the first `identityfile` of `ssh -F ~/.ssh/config -G -p
    <port> $d_user@127.0.0.1` that has a `.pub` (ssh's defaults, `id_rsa` first, when none
    is configured). `ssh -G` prints `~` and `%d` unexpanded.
- **`ssh-keygen` and `ssh` find `~/.ssh` from the passwd entry, not `$HOME`.** Always pass
  `-f ~/.ssh/known_hosts` (and `-o UserKnownHostsFile=`/`-i` to ssh) when the path
  matters. Without it, a unit test with a fake `HOME` rewrites the real user's
  known_hosts.
- **`ssh-keygen -R` silently keeps lines whose key data doesn't parse**, so tests need real
  keys (`ssh-keygen -q -t ed25519 -N '' -f "$tmp/k"`), not made-up `AAAA…` strings.
- known_hosts entries are often hashed (`HashKnownHosts yes`), so `grep` can't find them.
  Use `ssh-keygen -F '[127.0.0.1]:7901' -f FILE`.
- A non-standard port is stored as `[host]:port`, brackets included.

## Testing

Unit tests (`tests/test_env.sh`, stubbed podman) cover:
- `d_ssh=1` port publishing (only with `d_ssh=1`, on `d_bind`, once after `env.rc` is
  sourced twice, for Ubuntu, Debian, Fedora and `base`, not for a distro left out of
  `d_ssh_distros`; Arch isn't selectable on an arm64 host, so it has no unit case),
- `d_ssh_enroll` (stdin of `d_exec -i`, `known_hosts` entries dropped with generated keys,
  works on `base` and Fedora, bad key and a left-out distro refused),
- `d_ssh` (refuses an unpublished or moved port; stub `podman port`), and
- default key selection from a `~/.ssh/config` `IdentityFile` (real `ssh -G`).
An expected failure inside `run_env` needs `|| true` (it runs under `set -e`). Set
`d_target=…; d_select N` as statements; a `d_target=x d_select N` prefix lasts only for
that call. Joined `$(…)$(…)` outputs are one line: count with `grep -o … | wc -l`, not
`grep -c`. A local `.env` that sets `d_target` breaks many tests: run them without one.

In nested podman (see `nested-testing`), with a scratch key so your own `~/.ssh` is left
alone (`u=$(id -un)`: `$USER` may be empty in an agent's shell):
```bash
d_target=browser; d_select 9; d_ssh=1 d_run; _d_wait_ready 90
ssh-keygen -q -t ed25519 -N '' -f "$s/k"; d_ssh_enroll "$s/k.pub"
o=(-i "$s/k" -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes)
ssh -p 7909 "${o[@]}" "$u@127.0.0.1" 'env | grep -E "^(D_NAME|container|PATH|VNC_PASSWORD)="; grep CapAmb /proc/self/status'
echo pwd | sftp -P 7909 "${o[@]}" "$u@127.0.0.1"
scp -P 7909 "${o[@]}" FILE "$u@127.0.0.1":; scp -O -P 7909 "${o[@]}" FILE "$u@127.0.0.1":
ssh -p 7909 -o PubkeyAuthentication=no -o BatchMode=yes "$u@127.0.0.1" true   # refused
ssh -p 7909 "${o[@]}" root@127.0.0.1 true                                     # refused
podman exec "$d_name" pkill -x dropbear; sleep 5; podman exec "$d_name" pgrep -a dropbear
```
Expect `D_NAME`, `container=podman`, the container's `PATH` (with `/usr/local/bin` and
the sbin directories; also in `ssh -t … bash -l`), no `VNC_PASSWORD` or `VNC_SSH_PATH` or
`BASH_ENV`, `CapAmb` all zeros, both scp modes, and Dropbear back within a few seconds.
Then `podman rm -f` the instance and `podman unshare rm -rf` its home (or `d_rm`). Check
the desktops on top too (`d_build`, `d_test`).

When `source ./env.rc` isn't usable (a sandbox can refuse it), run the image directly:
`podman run -d --init --userns=keep-id --cap-add=NET_RAW -e D_NAME=x -p 127.0.0.1:P:2222
-v HOME:/home/$u --security-opt label=disable IMAGE`, with `~/.ssh/authorized_keys` (and,
for a VNC stage, `~/.config/tigervnc/passwd.init`) in `HOME`. `d_build TARGET` tags only
that stage: a `base` stage image ID is in the build log after its `CMD` step.

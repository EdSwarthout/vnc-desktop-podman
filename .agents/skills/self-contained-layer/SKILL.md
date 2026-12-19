---
name: self-contained-layer
description: >-
  Checklist and pattern for adding a self-contained stage or layer directory under
  container/<name>/ in vnc-desktop-podman (with its own Containerfile, optional
  <name>-start.sh CMD wrapper, and container/<name>/env.rc sourced at the end of top-level
  env.rc). Use when adding a new layer, daemon, or agent desktop without modifying shared
  container/start.sh or top-level env.rc functions.
---

# Self-Contained Stage / Layer Directories

A layer that needs runtime setup or `env.rc` changes keeps them in `container/<name>/`,
not in the shared `container/start.sh` or the top-level `env.rc` functions.
Reference examples in the repo: `container/sshd/` (daemon + start wrapper + `d_run` wrapper +
helpers), `container/user-files/` (generic overlay `Containerfile` + `d_pull`/`d_build`
wrappers + `d_build_user_files`), and `container/cli-installers/` (the same overlay pattern,
on by default, sourced before user-files so its layer comes first). `chrome/env.rc` is an older helper-only extension (no layer
directory of its own).

## 1. Directory layout (`container/<name>/`)
- `Containerfile` — `ARG BASE=...`, `FROM ${BASE} AS <distro>`, `ARG USERID`, `ARG USER_UID`,
  `ARG USER_GID`, ending with `USER ${USERID}`.
- `README.md` — build/run commands, targets/ports, and layer-specific notes.
- `<name>-start.sh` (only if the layer needs per-boot setup or a background daemon).
- `env.rc` (only if the layer adds targets, ports, helpers, or wraps a shared `env.rc` function).

## 2. Boot wrapper (`container/<name>/<name>-start.sh`)
Copy to `/usr/local/bin/<name>-start.sh` and set it as the image's `CMD`:
1. **Strip ambient caps** first (just like `container/start.sh`): when `CapAmb` in
   `/proc/self/status` is non-zero, re-exec through
   `setpriv --inh-caps=-all --ambient-caps=-all "$0" "$@"`.
2. **Idempotent per-boot home setup**: run any needed setup in `$HOME`, but **never create
   `~/.bashrc`** so `start.sh`'s first-boot `/etc/skel` seeding still runs.
3. **Background daemons**: start any extra daemons as background jobs with their own
   restart loop (`start.sh` does not wait for them).
4. **Hand off to `start.sh`**: end with `exec /usr/local/bin/start.sh "$@"`.

## 3. Host/nested helper extension (`container/<name>/env.rc`)
Source it with a single line at the end of top-level `env.rc` (after `.env`):
```bash
# <short description>: see container/<name>/env.rc
source "$_d_rcdir/container/<name>/env.rc"
```
Inside `container/<name>/env.rc`:
- Add `# shellcheck disable=SC2034,SC2154  # tables and settings belong to ../../env.rc`.
- **Register user-configurable settings in `_d_layer_vars`**: because `container/<name>/env.rc`
  runs after `.env`, default each setting with `${var:-default}` (or `declare -p var ... || var=()`)
  and append its name to `_d_layer_vars+=(...)`. Top-level `env.rc` unsets `_d_layer_vars`
  before sourcing `.env` on re-source, so stale shell values (e.g. `d_pod` left over from
  `webuipod/env.rc`) clear cleanly instead of sticking across re-sources.
- **Extend tables safely** (because this runs after `.env`, use `${…:-default}` for scalars
  and associative-array entries, and guard array appends against duplicates on re-source):
  ```bash
  [[ " ${d_agents[*]} " == *" <name> "* ]] || d_agents+=(<name>)
  d_agent_abbrs[<name>]=${d_agent_abbrs[<name>]:-<abbr>}
  d_agent_fulls[<abbr>]=${d_agent_fulls[<abbr>]:-<name>}
  d_vnc_ports0[<name>]=${d_vnc_ports0[<name>]:-<vnc_base>}
  d_novnc_ports0[<name>]=${d_novnc_ports0[<name>]:-<novnc_base>}
  d_descs[<name>]=${d_descs[<name>]:-"<description>"}
  [[ " ${d_targets_ubuntu[*]} " == *" <desktop>-<name> "* ]] || d_targets_ubuntu+=(<desktop>-<name>)
  ```
- **Wrap a shared function via `eval`**: save the original under a private name and redefine
  the public function through `eval` so `shellcheck` (which reads both files) sees only one
  definition and re-sourcing `env.rc` never wraps twice:
  ```bash
  _d_run_<name>() {
      _d_need_instance || return
      local d_run_opts=("${d_run_opts[@]}" ...)   # local copy seen via dynamic scope
      _d_run_<name>_orig
  }
  if ! declare -f d_run | grep -q _d_run_<name>; then
      eval "$(declare -f d_run | sed '1s/^d_run /_d_run_<name>_orig /')"
      eval 'd_run() { _d_run_<name>; }'
  fi
  ```
  Use `local` copies of arrays such as `d_run_opts` in the wrapper so the original function
  sees them through bash's dynamic scope without mutating the caller's global array.

## 4. Build context, CI, and tests
- Add every `COPY` source under `container/<name>/` as a `!` allow-list line in `.containerignore`.
- Add `container/<name>/env.rc` and any shell scripts under `container/<name>/` to
  `bash_scripts` or `sh_scripts` in `tests/shellcheck.sh` (CI runs it and fails on
  unregistered shell scripts).
- Add stubbed-podman unit tests in `tests/test_env.sh` covering naming/ports, `d_build` / `d_run`,
  and **re-sourcing `env.rc` twice** (`source env.rc; source env.rc`) to prove no double-wrapping
  or duplicate table entries.
- Run `bash tests/shellcheck.sh`, `bash tests/test_env.sh`, and `bash tests/doc_paths.sh`.

# CLI Installers Plan: `container/cli-installers/` as an end-of-build overlay layer

> **Status:** Implemented (`container/cli-installers/{Containerfile,env.rc}`).

## Context

The `install_*` scripts (`install_claude`, `install_agy`, `install_opencode`, `install_codex`,
`install_grok`, `install_t3code`, the `$HOME` GUI installers `install_*_desktop`, and
`install_browser_helium`) used to be copied by
`COPY --chmod=755 container/cli-installers/ /usr/local/bin/` in every distro `browser` stage
(`container/{deb,fedora,archlinux,nvidia}/Containerfile`). So any edit to an installer, such
as adding `install_browser_helium` ([plan 06](06-helium-browser.md)), invalidated the
`browser` layer and every desktop and agent layer built on it, which is a full rebuild.

The installers only touch the home at run time, so nothing in the image depends on them at
build time; a grep found no `RUN install_*`. They can be applied last, like
`user_files.tar` ([`container/user-files/`](../../container/user-files/env.rc)).

## Design

- **`container/cli-installers/Containerfile`**: `FROM ${BASE} AS cli-installers` then
  `COPY --chmod=755 container/cli-installers/install_* /usr/local/bin/`. The context is the
  repo root, already allowed by `!container/cli-installers` in `.containerignore`. `COPY`
  writes root-owned files whatever the image's `USER`, so USER, CMD, ENV, EXPOSE and labels
  carry over unchanged. No `USER` switch is needed, unlike the user-files layer.
- **`container/cli-installers/env.rc`**: sourced by the top-level `env.rc` **just before**
  `container/user-files/env.rc`. It provides:
  - `d_cli_installers=1` (default; `0` turns it off).
  - `d_build_cli_installers [podman build options...]`, which rebuilds
    `localhost/$_d_image:$_d_tag` in place from itself.
  - `d_pull` and `d_build` wrappers using the same re-source-safe `eval`/`declare -f` idiom as
    user-files, with their own `_d_ci_in_build` guard so only the **top-level** target gets
    the layer, not the parents that `d_build` rebuilds in subshells.
- **Order:** because user-files wraps after cli-installers, its wrapper is the outer one. A
  build runs: target chain → cli-installers layer → user-files layer. `d_pull` follows the
  same order, so a pulled GHCR image gets the checkout's installers.
- **Automatic hooks only run when the image exists.** With real podman it always does
  after a successful `d_build`/`d_pull`. This keeps stubbed-podman tests and dry runs
  working. The explicit `d_build_cli_installers` still errors on a missing image.
- **Distro stages:** the `COPY` and its comment block are removed from `deb`, `fedora`,
  `archlinux` and `nvidia`. Comments that listed "the CLI installers" in the browser and
  desktop stages now point to the overlay.
- **Release workflows** (`release-images.yml`, `release-nvidia-images.yml`): a step after the
  agent images are built applies the same `Containerfile` to each published image. The
  existing smoke tests (`test -x /usr/local/bin/install_{claude,agy,codex,opencode}`) now
  check that the overlay ran.

### Invariant: installers run from anywhere

Each `install_*` must work from `/usr/local/bin`, straight from a checkout
(`container/cli-installers/install_x`), or from a copy (for example `~/bin`). That means:
no lookups relative to its own path (`$0`, `BASH_SOURCE`, `dirname`) and no calls to a
sibling installer by its `/usr/local/bin` path. This already held when the layer was
introduced. The only `/usr/local` reference is `install_podman_desktop`'s guarded
`[ -x /usr/local/bin/vnc-podman-sock ]`, a runtime helper from the `base` image. It is now
enforced by a grep in `tests/shellcheck.sh`.

### Caveat (same as user-files)

Only the target you build or pull gets the overlay. When a child's `d_build` rebuilds a
parent target (for example `lxqt` for `lxqt-opencode`), the parent's tag is re-pointed at
its clean cached image, without the installers. Run `d_build` (cheap, all cached) or
`d_build_cli_installers` on that target before running it on its own.

## Verification

- `bash tests/shellcheck.sh` (with the anywhere-invariant grep), `bash tests/test_env.sh`
  (new section 12b), and `bash tests/doc_paths.sh` all pass. Section 12b checks:
  - `d_build` applies the layer once, on the top-level target, after it and before
    user-files, and is safe on re-source.
  - `d_pull` applies it.
  - `d_cli_installers=0` skips it.
  - A missing image is refused by `d_build_cli_installers`.
- Nested real build: `d_target=lxqt d_build` shows the overlay build last, and
  `/usr/local/bin/install_browser_helium` is executable in the image. Touching an installer
  rebuilds only the overlay layer.

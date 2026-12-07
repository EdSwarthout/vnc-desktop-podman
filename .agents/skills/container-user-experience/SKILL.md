---
name: container-user-experience
description: >-
  Audit and improve the experience of end users running vnc-desktop-podman containers
  (first-boot ergonomics, persistence, in-container agent/dev workflows, upstream skills
  and tools, and user-facing docs). Use when reviewing changes, evaluating external tools
  or plugins (like NVIDIA/skills), or looking for practical ways to help container users.
---

# Helping Users of `vnc-desktop-podman` Containers

Use this skill to look past build/test mechanics and ask: **what makes life smoother for
someone actually working *inside* a running container instance?**

## 1. Separate repo-contributor tooling from container-user value
- A config committed to this repo (e.g. an editor setting like `.cursor/settings.json`)
  only affects someone editing `vnc-desktop-podman` on the host — it does nothing for a
  user inside a running desktop container.
- Always distinguish:
  - **Repo work**: building, testing, and maintaining `vnc-desktop-podman`.
  - **Container work**: what a user does inside `$HOME` over VNC/noVNC, SSH, JupyterLab,
    or with coding agents (`antigravity`/`agy`, Claude Code, Codex, OpenCode, Cursor).

## 2. Check the four places container users hit friction
1. **First boot & fresh vs. existing homes**
   - Home is a host bind-mount (`$d_home` → `/home/$d_user`), so build-time files in
     `/home/$USERID` are hidden. Anything needed per user belongs in idempotent runtime
     setup or clear docs.
   - Watch for first-launch surprises: GNOME keyring prompts on Chrome's first run,
     UID/GID mismatches on pulled GHCR images (`1001:1001` vs `1000:1000`), port
     collisions across shared agent port ranges, or missing optional tools (e.g. `npm`
     omitted on NGC → `vnc-pkg install npm`).
2. **Persistence & updates**
   - Make it obvious what persists automatically in `$HOME` (code, `~/.local/bin` CLIs,
     `uv` venvs under `~`, user-installed agent skills/configs, Chrome profile) vs. what
     lives in the image layer (`/opt/*`, `vnc-pkg` packages → `d_commit` or rebuild).
3. **Container-specific constraints**
   - No general `sudo` (`vnc-pkg` for OS packages), no screen locking (`tests/lock.sh`),
     no GPU inside nested containers (`/dev/nvidiactl` absent), and on NGC images:
     `/etc/pip/constraint.txt` (`PIP_CONSTRAINT` / `UV_CONSTRAINT`) protects PyTorch/JAX
     and `nvcdl` ships system `libcudnn` (don't overlay `nvidia-cudnn-cu*`).
   - Whenever recommending an upstream tool, guide, or agent skill, call out any step
     that clashes with these invariants.
4. **In-container agent & developer ecosystem**
   - Actively look for upstream skills, CLI helpers, MCP servers, and workflow recipes
     that make agents *inside* the container more useful for the container's target stack
     (for example: [NVIDIA/skills](https://github.com/NVIDIA/skills) for CUDA/cuDNN/JAX/PyTorch
     inside NGC desktops, `chrome-devtools-mcp` in `devtools`, SSH port-forwarding for
     JupyterLab/TensorBoard).

## 3. Pick the right delivery mechanism
- **Bake into the image** only when the addition is lightweight, broadly useful, and safe
  across rebuilds (keeps image size, package-cache rules, and no-root invariants intact).
- **Document a copy-pasteable recipe** in `docs/NVIDIA-NGC-Getting-Started.md` or
  `docs/README.md` when a tool is optional, heavy (like `npm` on Ubuntu 24.04), or
  user/project-scoped (like installing skills into `$HOME` or `.agents/skills/`).
- **Self-updating per-home installer** (`container/cli-installers/`) when a fast-moving
  CLI belongs in `~/.local/bin` so it persists and updates without image rebuilds.
- **Dotfile seeding** (`d_user_files` / `d_build_user_files`) when users want personal
  configs or skills automatically seeded into new homes.

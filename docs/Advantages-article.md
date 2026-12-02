# A full Linux desktop for your AI agent, in a rootless container

I wanted a place where a coding agent can do anything it needs — browse, build, run
containers, click around a GUI — without being able to touch my real machine. So I
built vnc-desktop-podman: Linux desktops (Ubuntu 26.04, Debian 13, Fedora 45, and Arch
Linux) in rootless podman containers, reachable over VNC, a browser tab or SSH.

Here is what I like about it.

## 1. No general root, anywhere

The container is rootless podman on the host, and the user inside has no general `sudo`
(only a boot-time sub-ID fixer and `vnc-pkg`, which installs/removes/upgrades validated
repository packages, saved per instance with `d_commit`). Everything the desktop needs is
baked into the image. If the agent goes wrong, the blast radius is one home directory.

## 2. Four distros, ten desktops (X11 and Wayland), and ready-to-use agent desktops

Each distro builds `base → vnc → browser`, and modular per-desktop Containerfiles layer
on top: XFCE, LXQt, GNOME Flashback, KDE Plasma, MATE, Cinnamon, plus Wayland **labwc**
and **GNOME Shell 50** (`gnomewl`) on Ubuntu; GNOME Shell 48 on Debian; XFCE and LXQt on
Fedora; Openbox, Wayland **labwc**, and **Hyprland** (GPU render node) on Arch Linux —
plus agent desktops (OpenCode, Google Antigravity, ChatGPT with Codex, and Claude Desktop)
and a Chrome DevTools automation image. Wayland desktops render on the CPU by default and
optionally use an Intel or AMD GPU render node (`d_dri_render=auto`). Pick any combination
with `d_distro` and `d_target`. Each instance gets its own name, ports, and home directory
(`u26-lxqt-6901`), so trying another desktop or distro leaves your setup alone.

## 3. Your home survives rebuilds

Each instance keeps its home on the host as a volume. Rebuild the image as often as
you like: browser profile, settings, and coding-agent CLIs stay put.

## 4. Containers inside the container

Every stage has its own nested rootless podman. The agent can build and run
containers without ever seeing the host's images — and it can build this very image
and start a desktop inside the desktop to test its own changes.

## 5. The agent can see and test what it built

A screenshot script works on every desktop, and `d_test` runs automated checks (nested
podman, screen-lock prevention, noVNC, Chrome rendering, Wayland pointer input, and
session restart) on throwaway instances, so an agent can start a nested instance, inspect
a screenshot, and verify its own changes. That is how most of the desktop stages were
debugged.

## 6. Easy to reach, easy to run many

Open it in a browser tab through noVNC, use any VNC client, or log in over SSH
(`d_ssh=1`, keys only) for a shell, SFTP or `scp`. Instances are
numbered, each with its own ports and home, so running several side by side is one
command each.

## 7. Small things done properly

The VNC password never sits in the container's environment. Screen locking is off
everywhere, because a user with no password could never unlock it. Logging out stops
the container. Per-distro package caches (shareable over NFS) keep rebuilds fast.

## What it is not

VNC traffic is unencrypted and the ports listen on all interfaces by default, so this
is for a trusted LAN or behind an SSH tunnel (`d_bind=127.0.0.1` in `.env`), not the
open internet. (noVNC serves HTTPS with a self-signed or mkcert certificate.)

Google Chrome (Chromium on Arch) and installers for coding-agent CLIs (Claude Code,
Antigravity, OpenCode, Codex CLI, Grok, T3 Code) are included in every `browser` image;
dedicated agent desktops add OpenCode Desktop, the Google Antigravity App + Python SDK,
the preview ChatGPT desktop app with Codex, and the beta Claude desktop app.

Apache 2.0, on GitHub: <https://github.com/EdSwarthout/vnc-desktop-podman>

# Add Selkies as an optional third viewer in vnc-desktop-podman

## How the projects differ
- **Purpose:** yours is a desktop and agent *environment*: 4 distros plus NGC, about 12 desktops, homes, ports, nested podman, installers. Selkies is a *streaming server* with a web client; its images are a reference use of it.
- **Display:** yours uses Xvnc plus websockify/noVNC (wayvnc or RDP on Wayland). Selkies captures an X11 or Wayland display and sends H.264/H.265/VP9/AV1 video.
- **Only in Selkies:** audio, mic/webcam/gamepad, GPU encoding, file transfer, printing, view-only links, recording, and a Computer Use API for agents.
- **Only in yours:** native VNC viewers, SSH, Fedora/Arch/NGC images, no general root (Selkies' images give the user `sudo`), sequential shared homes, `d_commit`.

## Recommendation
Run the Selkies server beside Xvnc, on the same `:1` display. TigerVNC and noVNC stay as they are. Don't rebase on Selkies' images: they are Ubuntu/Debian only, use uid 1000, and bring their own entrypoint and s6.

Evidence: Selkies' fallback X11 capture is written for any X server, and the Xvnc in this instance has the extensions it relies on (MIT-SHM, DAMAGE, XFIXES, XTEST, RANDR). I have not run the two together.

## Steps
1. **Trial, no repo changes.** Run the pinned 2.3.1 release, checked against `SHA256SUMS`, on a nested `lxqt` instance. Check picture, keyboard, clipboard, resize with a VNC client also connected, and CPU use against noVNC. **Stop here if it isn't clearly better.**
2. **New layer `container/selkies/`** (`Containerfile`, `selkies-start.sh`, `env.rc`, `README.md`). It overlays the `.deb`/`.rpm`/Arch package after `cli-installers` and before `user-files`, using the existing `d_build`/`d_pull` wrapper pattern.
3. **Startup.** `selkies-start.sh` becomes the `CMD`, starts a background restart loop, then `exec`s `sshd-start.sh`. The loop waits for the X socket and certificate. A Selkies crash never stops the desktop, and `start.sh` stays unchanged.
4. **Settings and ports.** `d_selkies=1` (default 0) applies to build and run. Host port is VNC port + 2000 (8901–9749, clear of SSH's 7901–8749), container port 6081 (8080 clashes with Open WebUI in pods). Publish through `d_podrun_opts` so `d_bind` and `d_pod` work. Add a `d_selkies_open` helper.
5. **Login and TLS.** HTTPS only, with the noVNC certificate. The password goes in a mode-600 file, never in container env. TigerVNC's `passwd` keeps only 8 characters, so the wrapper saves the full one from `passwd.init`; existing homes need `VNC_PASSWORD` supplied once.
6. **Audio.** Start PipeWire, its Pulse server and an `output` sink before the session, and export `PULSE_SERVER` so apps inherit it. Mic, webcam and remote commands stay off.
7. **GPU encoding.** Reuse `d_dri_render` for Intel/AMD (VA-API) and `d_gpu` for NVENC on NGC, with CPU fallback. This speeds up encoding only; OpenGL apps on Xvnc still render on the CPU.
8. **Tests and docs.** Extend `tests/test_env.sh` (ports, double sourcing, no leaked password), `tests/shellcheck.sh`, `.containerignore` and a smoke test, then the docs, `AGENTS.md` and `runtime-and-env` skill.

## Later, each on its own
- Computer Use API for the agent desktops: loopback only, with a token.
- `labwc` through `SELKIES_WAYLAND_HOST_DISPLAY`; leave `gnomewl` and `hyprland` until that works.
- A dashboard "Open Selkies" button (Plan 03).

## Risks
- VNC and Selkies clients can fight over screen size; if so, turn Selkies' resize off by default.
- Selkies' UI scaling writes desktop settings into the home, which matters for shared homes.
- Release builds include GPL x264/x265, so keep the layer out of your published GHCR images for now.

## Decisions for you
- Is opt-in (`d_selkies=0`) right, or should `desktops` include it by default? I suggest opt-in.
- Which matters most: audio, smoother video, or the agent API? I assumed video, then audio.

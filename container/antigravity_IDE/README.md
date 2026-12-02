# Google Antigravity IDE agent desktop (`d_target=gnome-antigravity_IDE` / `gnome-agyide`)

Adds the standalone VS Code-based **Google Antigravity IDE** from Google's apt
repository (`antigravity-debian`, amd64 and arm64) on top of the
[`gnome-antigravity`](../antigravity/README.md) image (Antigravity App, Python SDK, and
`install_agy` for the `agy` CLI).

> [!NOTE]
> **Historical reference only:** These APT and RPM repositories were provided for legacy
> Antigravity 1.x releases and are no longer updated. For the Antigravity App and later,
> please use the App ([`gnome-antigravity`](../antigravity/README.md)).

## Build and run

```bash
source env.rc
d_target=gnome-antigravity_IDE d_build     # or d_target=gnome-agyide d_build
d_select 1
d_target=gnome-agyide d_run                # u26-gnome-agyide-7251 (VNC 7251, noVNC 6431)
d_target=gnome-agyide d_vnc                # or d_novnc
```

| Distro | Target | Container name and home under `$d_dir` | VNC | noVNC |
|--------|--------|----------------------------------------|-----|-------|
| ubuntu | `gnome-antigravity_IDE` (`gnome-agyide`) | `u26-gnome-agyide-<VNC port>` | 7250+N | 6430+N |

Nested (from inside an instance) it prefixes the parent's VNC port: `<parent port>-<that name>`.

## Launching and layout

Launch the IDE with the session's D-Bus and display environment:

```bash
d_target=gnome-agyide d_exec -s -d antigravity-ide
```

- **Antigravity App** stays at `/usr/local/bin/antigravity` and menu entry **Antigravity**.
- **Antigravity IDE** is wrapped at `/usr/local/bin/antigravity-ide` (`--no-sandbox
  --password-store=basic`) with menu entry **Antigravity IDE** (`antigravity-ide.desktop`)
  and `antigravity-url-handler.desktop` pointed at the wrapper so browser OAuth callbacks work.
- **Updating:** rebuild with `d_target=gnome-antigravity_IDE d_build_fresh` (or update inside an
  instance with `vnc-pkg upgrade` + `d_commit`).

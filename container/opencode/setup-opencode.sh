#!/bin/sh
# Shared post-install setup for OpenCode Desktop (Ubuntu .deb and Fedora .rpm).
# Supports both OpenCode 2.6.4+ (native opencode-rune in /usr/bin/opencode with CLI at
# /usr/share/opencode/opencode-cli) and legacy <2.6.4 Electron packages (in /opt/OpenCode).
set -e

if [ -x /usr/bin/opencode ] && [ -x /usr/share/opencode/opencode-cli ]; then
    # OpenCode 2.6.4+ (opencode-rune native desktop client): no Electron sandbox, keyring,
    # or ANGLE flags needed. Keep /usr/local/bin/ai.opencode as the desktop launcher so
    # `ai.opencode` works alongside `opencode` (the CLI symlink in /usr/local/bin, ahead
    # of /usr/bin on PATH).
    cat > /usr/local/bin/ai.opencode <<'EOF'
#!/bin/sh
exec /usr/bin/opencode "$@"
EOF
    chmod +x /usr/local/bin/ai.opencode
    # X11 (Xvnc) dlopens libxkbcommon-x11.so.0, which the upstream package omits from Depends/Requires.
    if command -v ldconfig >/dev/null 2>&1 \
        && ! ldconfig -p | grep -q 'libxkbcommon-x11\.so\.0'; then
        echo "setup-opencode: libxkbcommon-x11.so.0 not found (required on X11)" >&2
        exit 1
    fi
    cli_bin=/usr/share/opencode/opencode-cli
elif [ -x /opt/OpenCode/ai.opencode ] && [ -x /opt/OpenCode/resources/opencode-cli ]; then
    # Legacy Electron package (<2.6.4): Electron's sandbox needs user namespaces or a
    # setuid chrome-sandbox, neither of which works in a rootless container: a wrapper in
    # /usr/local/bin (ahead of /usr/bin/ai.opencode on PATH) adds --no-sandbox,
    # --password-store=basic (no keyring daemon / password), and conditional
    # --use-angle=swiftshader (avoids Xvnc GLX/EGL vsync errors while keeping WebGL).
    cat > /usr/local/bin/ai.opencode <<'EOF'
#!/bin/sh
angle=--use-angle=swiftshader
for a in "$@"; do
    case $a in --use-angle=*|--use-gl=*|--disable-gpu) angle= ;; esac
done
if [ -n "$angle" ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
    for n in /dev/dri/renderD*; do
        [ -r "$n" ] && [ -w "$n" ] || continue
        [ "$(cat "/sys/class/drm/${n##*/}/device/vendor" 2>/dev/null)" != 0x10de ] || continue
        angle=; break
    done
fi
exec /opt/OpenCode/ai.opencode --no-sandbox --password-store=basic ${angle:+"$angle"} "$@"
EOF
    chmod +x /usr/local/bin/ai.opencode
    cli_bin=/opt/OpenCode/resources/opencode-cli
else
    echo "setup-opencode: unrecognized OpenCode Desktop layout" >&2
    exit 1
fi

# Point the menu entries at /usr/local/bin/ai.opencode (the build fails if a new package's
# .desktop files no longer have an expected Exec=).
for f in ai.opencode.desktop.desktop opencode-desktop.desktop; do
    sed -i -E 's#^Exec=(/opt/OpenCode/ai\.opencode|/usr/bin/opencode)([[:space:]]|$)#Exec=/usr/local/bin/ai.opencode\2#' \
        "/usr/share/applications/$f"
    grep -q '^Exec=/usr/local/bin/ai.opencode' "/usr/share/applications/$f" \
        || { echo "$f: Exec= not pointed at the wrapper" >&2; exit 1; }
done

# The terminal UI: `opencode` is the desktop app's bundled CLI (one copy in the image),
# ahead of /usr/bin/opencode (the 2.6.4+ desktop binary) on PATH.
# install_cli_opencode (from the cli-installers overlay, run as the user like install_cli_claude)
# installs opencode's own build in ~/.opencode/bin, which wins on PATH from the next
# shell on.
ln -sf "$cli_bin" /usr/local/bin/opencode
[ "$(command -v opencode)" = /usr/local/bin/opencode ]
opencode --version

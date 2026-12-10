#!/bin/bash
set -eu

# Electron's Chromium sandbox cannot start in this rootless container. The ChatGPT
# app also includes Codex; basic password storage avoids depending on an unlockable
# desktop keyring (the container user has no login password).
cat > /usr/local/bin/chatgpt <<'EOF'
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
exec /usr/bin/chatgpt --no-sandbox --password-store=basic ${angle:+"$angle"} "$@"
EOF
chmod 755 /usr/local/bin/chatgpt

# Point the vendor desktop entry through the wrapper, and fail the build if the
# package changes its desktop-file path or Exec command.
desktop=/usr/share/applications/chatgpt.desktop
if [ ! -f "$desktop" ]; then
    desktop=$(find /usr/share/applications -maxdepth 1 -iname '*chatgpt*.desktop' -print -quit)
fi
[ -n "$desktop" ] && [ -f "$desktop" ]
sed -i 's|^Exec=.*|Exec=/usr/local/bin/chatgpt %U|' "$desktop"
grep -q '^Exec=/usr/local/bin/chatgpt' "$desktop"

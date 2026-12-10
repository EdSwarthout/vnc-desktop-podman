#!/bin/sh
set -eu

# Electron's Chromium sandbox cannot start in this rootless container, and the container
# user has no login password to unlock a desktop keyring.
test -x /usr/bin/cursor
cat > /usr/local/bin/cursor <<'EOF'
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
exec /usr/bin/cursor --no-sandbox --password-store=basic ${angle:+"$angle"} "$@"
EOF
chmod 755 /usr/local/bin/cursor

# Point Cursor's desktop entries through the wrapper, and fail the build if none are
# found or if any Exec= line was not rewritten.
found=0
for desktop in /usr/share/applications/*cursor*.desktop; do
    [ -f "$desktop" ] || continue
    found=1
    sed -i 's|^Exec=[^ ]*|Exec=/usr/local/bin/cursor|' "$desktop"
    grep -q '^Exec=/usr/local/bin/cursor' "$desktop"
    if grep '^Exec=' "$desktop" | grep -qv '^Exec=/usr/local/bin/cursor'; then
        echo "setup-cursor.sh: unpatched Exec= in $desktop" >&2
        exit 1
    fi
done
[ "$found" -eq 1 ]

#!/bin/sh
set -eu

# Electron's Chromium sandbox cannot start in this rootless container, and the container
# user has no login password to unlock a desktop keyring.
test -x /usr/bin/cursor
cat > /usr/local/bin/cursor <<'EOF'
#!/bin/sh
exec /usr/bin/cursor --no-sandbox --password-store=basic "$@"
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

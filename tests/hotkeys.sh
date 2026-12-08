#!/bin/bash
# hotkeys.sh: verify display-transport chord delivery and clean modifier release across
# X11 desktops (Xvnc :1), Wayland desktops (labwc/hyprland via foot + wtype), and the
# gnomewl RDP-in-VNC bridge (keys injected on VNC_DISPLAY :1 -> xfreerdp3 -> grd ->
# GNOME Shell). Desktop stock shortcuts are left untouched.
# Run inside a throwaway instance with the session environment (`d_exec -s`).
set -u

export DISPLAY=${DISPLAY:-:1}
kdisp=$DISPLAY
bridge=0
wl_dir=${XDG_RUNTIME_DIR:-/tmp/runtime-$(id -u)}
wl_disp=${WAYLAND_DISPLAY:-wayland-0}

if [ -n "${VNC_DISPLAY:-}" ] && [ "$VNC_DISPLAY" != "$DISPLAY" ]; then
    mode=x11 need="xdotool xterm python3" kdisp=$VNC_DISPLAY bridge=1
elif ! xdotool getmouselocation >/dev/null 2>&1 && [ -S "$wl_dir/$wl_disp" ]; then
    mode=wayland need="foot wtype python3"
    export XDG_RUNTIME_DIR=$wl_dir WAYLAND_DISPLAY=$wl_disp
else
    mode=x11 need="xdotool xterm python3"
fi

for c in $need; do
    command -v "$c" >/dev/null || { echo "hotkeys.sh: no $c in this image" >&2; exit 2; }
done

tmp=$(mktemp -d)
title=hotkey-test-$$
# Raw byte recorder inside the test terminal: writes each received byte as 2-digit hex on
# its own line so control chords (Ctrl+B -> 02), shifted keys (Shift+k -> 4b 'K'), and
# plain keys ('m' -> 6d) can be verified without line-discipline buffering.
cat > "$tmp/rec.py" <<'PY'
import os, sys, termios, tty
out = sys.argv[1]
fd = sys.stdin.fileno()
old = termios.tcgetattr(fd)
try:
    tty.setraw(fd)
    with open(out, "a", buffering=1) as f:
        while True:
            b = os.read(fd, 1)
            if not b or b == b"\x04":
                break
            f.write(f"{b[0]:02x}\n")
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
PY

if [ "$mode" = wayland ]; then
    foot -T "$title" python3 "$tmp/rec.py" "$tmp/hex" >/dev/null 2>&1 &
    term_pid=$!
    sleep 2
    kill -0 "$term_pid" 2>/dev/null || { echo "hotkeys.sh: test foot terminal didn't start" >&2; rm -rf "$tmp"; exit 1; }
else
    xterm -T "$title" -geometry 40x5+60+60 -e python3 "$tmp/rec.py" "$tmp/hex" &
    term_pid=$!
fi
trap 'kill $term_pid 2>/dev/null; rm -rf "$tmp"' EXIT

if [ "$mode" = x11 ]; then
    for _ in $(seq 20); do
        win=$(xdotool search --all --pid "$term_pid" --name "^$title\$" 2>/dev/null | head -1)
        [ -n "$win" ] && break
        sleep 0.5
    done
    [ -n "${win:-}" ] || { echo "hotkeys.sh: test xterm window didn't appear" >&2; exit 1; }
fi

focus_term() {
    if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-send >/dev/null; then
        dbus-send --session --print-reply --dest=org.gnome.Shell /org/gnome/Shell \
            org.freedesktop.DBus.Properties.Set string:org.gnome.Shell string:OverviewActive \
            variant:boolean:false >/dev/null 2>&1 || true
    fi
    if [ "$mode" = x11 ]; then
        # Press Escape on kdisp first in case Super+Space / Alt+Tab opened an app runner/menu
        DISPLAY=$kdisp xdotool key Escape 2>/dev/null || true
        sleep 0.3
        xdotool windowactivate "$win" 2>/dev/null || xdotool windowraise "$win" windowfocus "$win" 2>/dev/null || true
        sleep 0.4
    else
        wtype -k Escape 2>/dev/null || true
        sleep 0.3
    fi
}

send_chord() {
    if [ "$mode" = x11 ]; then
        DISPLAY=$kdisp xdotool key "$1"
        return
    fi
    local k m mods=() args=()
    IFS=+ read -ra k <<< "$1"
    for m in "${k[@]:0:${#k[@]}-1}"; do
        case $m in super) m=logo ;; esac
        mods+=("$m"); args+=(-M "$m")
    done
    args+=(-k "${k[-1]}")
    for m in "${mods[@]}"; do args+=(-m "$m"); done
    wtype "${args[@]}"
}

wait_hex() {
    local want=$1
    for _ in $(seq 15); do
        grep -qxF "$want" "$tmp/hex" 2>/dev/null && return 0
        sleep 0.2
    done
    return 1
}

fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1" >&2; fails=$((fails + 1)); }

# 1. Ctrl + Shift chords reach the terminal and release cleanly
focus_term
: > "$tmp/hex"
send_chord ctrl+b
send_chord shift+k
if [ "$mode" = x11 ]; then DISPLAY=$kdisp xdotool type m; else wtype m; fi
if wait_hex 02 && wait_hex 4b && wait_hex 6d; then
    ok "Ctrl+B (0x02), Shift+K ('K'), and plain 'm' delivered with clean modifier release"
else
    fail "chord delivery / modifier release (got: $(tr '\n' ' ' < "$tmp/hex" 2>/dev/null))"
fi

# 2. System chords (Super+Space and Alt+Tab) don't leave Super or Alt stuck
for chord in super+space alt+Tab; do
    send_chord "$chord"
    sleep 0.5
    focus_term
    : > "$tmp/hex"
    if [ "$mode" = x11 ]; then DISPLAY=$kdisp xdotool type q; else wtype q; fi
    if wait_hex 71; then
        ok "clean modifier release after $chord"
    else
        fail "modifier stuck or input lost after $chord (got: $(tr '\n' ' ' < "$tmp/hex" 2>/dev/null))"
    fi
done

# 3. gnomewl RDP bridge: Ctrl+Alt+Return must not drop xfreerdp3 out of fullscreen on VNC_DISPLAY
if [ "$bridge" -eq 1 ] && grep -q -- '-toggle-fullscreen' /usr/local/bin/vnc-session 2>/dev/null; then
    rdp_win=$(DISPLAY=$kdisp xdotool search --onlyvisible --class freerdp 2>/dev/null | head -1 || true)
    before_geom=''
    [ -n "$rdp_win" ] && before_geom=$(DISPLAY=$kdisp xdotool getwindowgeometry --shell "$rdp_win" 2>/dev/null | grep -E '^(WIDTH|HEIGHT)=' | tr '\n' ' ')
    DISPLAY=$kdisp xdotool key ctrl+alt+Return
    sleep 0.5
    focus_term
    : > "$tmp/hex"
    DISPLAY=$kdisp xdotool type r
    after_geom=''
    [ -n "$rdp_win" ] && after_geom=$(DISPLAY=$kdisp xdotool getwindowgeometry --shell "$rdp_win" 2>/dev/null | grep -E '^(WIDTH|HEIGHT)=' | tr '\n' ' ')
    if wait_hex 72 && [ -n "$before_geom" ] && [ "$before_geom" = "$after_geom" ]; then
        ok "gnomewl bridge keeps fullscreen across Ctrl+Alt+Return ($before_geom)"
    else
        fail "gnomewl bridge fullscreen changed ($before_geom -> $after_geom) or lost input"
    fi
fi

echo "$fails failed"
[ "$fails" -eq 0 ]

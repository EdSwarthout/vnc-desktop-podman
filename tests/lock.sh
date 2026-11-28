#!/bin/bash
# lock.sh: check that the screen of the VNC display ($DISPLAY, :1) can't be locked (the
# user has no password, so a locked screen couldn't be unlocked). Run inside an instance
# with the session's D-Bus address, e.g. from the host with `d_exec -s`; d_test does.
# ONLY IN A THROWAWAY INSTANCE: where locking does work, this locks its screen.
#
# It asks for a lock in every way it knows (the screensaver D-Bus interfaces, the
# desktops' lock commands, the usual keyboard shortcuts) and after each one types a line
# into an xterm of its own with xdotool (XTEST, which a locker's keyboard grab diverts,
# unlike events sent to the window). The line arriving means the screen isn't locked.
# Prints ok/FAIL per request, exits non-zero if any failed. Needs xdotool and xterm
# (stage vnc has both). On a Wayland desktop (no X server on $DISPLAY, a compositor
# socket in vnc-wayland's runtime dir) it uses foot and wtype instead (the Wayland
# virtual keyboard, whose input a session lock diverts too), and the new terminal has
# the focus (the compositor gives it to new windows). On gnomewl (VNC_DISPLAY, the Xvnc
# display, differs from DISPLAY, Xwayland's) the xterm opens on the Shell and the keys
# go in through the bridge on VNC_DISPLAY, so they reach the Shell over RDP as a VNC
# user's do.
set -u
export DISPLAY=${DISPLAY:-:1}
kdisp=$DISPLAY   # where xdotool sends keys
wl_dir=${XDG_RUNTIME_DIR:-/tmp/runtime-$(id -u)} wl_disp=${WAYLAND_DISPLAY:-wayland-0}
if [ -n "${VNC_DISPLAY:-}" ] && [ "$VNC_DISPLAY" != "$DISPLAY" ]; then
    mode=x11 need="xdotool xterm" kdisp=$VNC_DISPLAY
elif ! xdotool getmouselocation >/dev/null 2>&1 && [ -S "$wl_dir/$wl_disp" ]; then
    mode=wayland need="foot wtype"
    export XDG_RUNTIME_DIR=$wl_dir WAYLAND_DISPLAY=$wl_disp
else
    mode=x11 need="xdotool xterm"
fi
for c in $need; do
    command -v "$c" >/dev/null || { echo "lock.sh: no $c in this image" >&2; exit 2; }
done

tmp=$(mktemp -d)
title=lock-test-$$
# shellcheck disable=SC2016  # expanded by the sh inside the terminal
reader='while read -r l; do echo "$l" >> "$1"; done'
if [ "$mode" = wayland ]; then
    foot -T "$title" sh -c "$reader" sh "$tmp/typed" >/dev/null 2>&1 &
    term_pid=$!
    sleep 2
    kill -0 "$term_pid" 2>/dev/null || { echo "lock.sh: the test terminal didn't come up" >&2; exit 1; }
else
    xterm -T "$title" -geometry 40x4+50+50 -e sh -c "$reader" sh "$tmp/typed" &
    term_pid=$!
fi
trap 'kill $term_pid 2>/dev/null; rm -rf "$tmp"' EXIT
if [ "$mode" = x11 ]; then
    for _ in $(seq 20); do
        # by PID too: GNOME Shell's frame window has the same title
        win=$(xdotool search --all --pid "$term_pid" --name "^$title\$" 2>/dev/null | head -1)
        [ -n "$win" ] && break
        sleep 0.5
    done
    [ -n "${win:-}" ] || { echo "lock.sh: the test xterm didn't come up" >&2; exit 1; }
fi

# keys KEYS: one xdotool key chord (super+l, ctrl+alt+l), on either kind of display
keys() {
    if [ "$mode" = x11 ]; then DISPLAY=$kdisp xdotool key "$1"; return; fi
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

# typed TOKEN: focus the xterm, type TOKEN + Return, and see whether it arrived. Up to
# three tries, as a desktop that is still starting may move the focus (retrying can't
# get past a locker).
typed() {
    local try
    for try in 1 2 3; do
        # GNOME Shell starts in its overview (and returns to it when the last window
        # closes), where typing goes to the search field and windowactivate doesn't
        # help: close it (no-op elsewhere). --print-reply: the Shell ignores the call
        # if the caller has gone before it has looked at it.
        if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
            dbus-send --session --print-reply --dest=org.gnome.Shell /org/gnome/Shell org.freedesktop.DBus.Properties.Set \
                string:org.gnome.Shell string:OverviewActive variant:boolean:false >/dev/null 2>&1
            sleep 1
        fi
        if [ "$mode" = wayland ]; then
            wtype -d 20 "$1"
            wtype -k Return
        else
            # Without a window manager (stages vnc, chrome) activate fails: set the focus
            # directly. Not both: under GNOME Shell windowfocus takes the focus away again.
            xdotool windowactivate "$win" 2>/dev/null || xdotool windowraise "$win" windowfocus "$win" 2>/dev/null
            sleep 0.5
            DISPLAY=$kdisp xdotool type --delay 20 "$1"
            DISPLAY=$kdisp xdotool key Return
        fi
        for _ in $(seq 10); do
            if grep -q "$1" "$tmp/typed" 2>/dev/null; then
                [ "$try" -eq 1 ] || echo "lock.sh: $1 arrived at try $try" >&2
                return 0
            fi
            sleep 0.3
        done
    done
    return 1
}

fails=0 n=0
# try NAME COMMAND...: one lock request (its own failure doesn't matter: most desktops
# know only a few of them), then the typing test
try() {
    local name=$1; shift
    if declare -F "$1" >/dev/null; then "$@" >/dev/null 2>&1 </dev/null   # keys (a function)
    else timeout 5 "$@" >/dev/null 2>&1 </dev/null; fi
    sleep 3
    n=$((n + 1))
    if typed "token$n"; then echo "ok   $name"; else echo "FAIL $name: typing no longer reaches the desktop"; fails=$((fails + 1)); fi
}

typed token0 || { echo "lock.sh: typing doesn't reach the test xterm even before a lock request" >&2; exit 1; }

# D-Bus: a call may start the screensaver by activation, which is the point
if command -v dbus-send >/dev/null && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    while read -r dest path; do
        try "D-Bus $dest.Lock ($path)" dbus-send --session --type=method_call --dest="$dest" "$path" "$dest.Lock"
    done <<'EOF'
org.freedesktop.ScreenSaver /ScreenSaver
org.freedesktop.ScreenSaver /org/freedesktop/ScreenSaver
org.gnome.ScreenSaver /org/gnome/ScreenSaver
org.cinnamon.ScreenSaver /org/cinnamon/ScreenSaver
org.mate.ScreenSaver /
org.xfce.ScreenSaver /
EOF
else
    echo "skip D-Bus lock requests: no dbus-send or no DBUS_SESSION_BUS_ADDRESS (use d_exec -s)"
fi

# The desktops' own commands, where installed
while read -r cmd; do
    command -v "${cmd%% *}" >/dev/null || continue
    # shellcheck disable=SC2086  # the arguments are meant to split
    try "$cmd" $cmd
done <<'EOF'
xflock4
xdg-screensaver lock
loginctl lock-session
gnome-screensaver-command --lock
mate-screensaver-command --lock
cinnamon-screensaver-command --lock
xfce4-screensaver-command --lock
lxqt-leave --lockscreen
EOF

for keys in super+l ctrl+alt+l; do
    try "keys $keys" keys "$keys"
done

echo "$fails failed"
[ "$fails" -eq 0 ]

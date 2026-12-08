#!/bin/bash
set -e

# Capabilities added with `podman run --cap-add` (e.g. NET_RAW, for ping) are ambient for
# the non-root user, so every process of the session holds them, and bwrap then refuses to
# run ("Unexpected capabilities but not setuid"): desktops load icons through gdk-pixbuf ->
# glycin -> bwrap, so that fails and the session aborts. Clear them from the ambient set;
# they stay in the bounding set, so programs with file caps (ping: cap_net_raw=ep) still
# get them.
if [ "$(awk '/^CapAmb:/ { print $2 }' /proc/self/status)" != 0000000000000000 ]; then
    exec setpriv --inh-caps=-all --ambient-caps=-all "$0" "$@"
fi

# SHELL: nothing sets it (podman starts this without a login), so the whole session lacked
# it, and programs that take the user's shell from $SHELL fell back to /bin/sh (OpenCode's
# terminal: dash with a bare "$ " prompt). Use the passwd entry's shell, as login would.
SHELL=$(getent passwd "$(id -u)" | cut -d: -f7)
export SHELL=${SHELL:-/bin/bash}

# Strictly sequential home sharing: hold an exclusive kernel lock on
# ~/.config/vnc-desktop/.home.lock for the lifetime of start.sh so a second container
# (on the host or nested) can't mount and corrupt the same home concurrently. Opened
# with <> (no O_TRUNC) so an active holder's name isn't wiped before flock -n; background
# children close fd 9 (9>&-) so only start.sh (or stage base's sleep) holds it.
if command -v flock >/dev/null; then
    mkdir -p ~/.config/vnc-desktop
    exec 9<>~/.config/vnc-desktop/.home.lock
    if ! flock -n 9; then
        holder=$(head -n 1 ~/.config/vnc-desktop/.home.lock 2>/dev/null || true)
        echo "start.sh: home $HOME is already in use${holder:+ by $holder}; refusing concurrent start" >&2
        exit 1
    fi
    printf '%s\n' "${D_NAME:-$(hostname)}" > ~/.config/vnc-desktop/.home.lock
fi

# First-boot setup in the (volume-mounted) home dir

# New home: seed dotfiles from /etc/skel (the volume mount hides what useradd copied)
# and put ~/.local/bin (native Claude install) on PATH for non-login shells too. Last,
# any user_files.tar overlaid by d_build_user_files (container/user-files/), only here,
# on first boot: it replaces what's there (e.g. a .bashrc of your own), while the home
# dir's own mode is kept.
if [ ! -f ~/.bashrc ]; then
    cp -r --update=none /etc/skel/. ~/
    mkdir -p ~/.local/bin
    if ! grep -q '\.local/bin' ~/.bashrc 2>/dev/null; then
        cat >> ~/.bashrc <<'EOF'
if [ -d "$HOME/.local/bin" ] && [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
    export PATH="$HOME/.local/bin${PATH:+:${PATH}}"
fi
EOF
    fi
    if [ -f /usr/local/share/user_files.tar ]; then
        tar -C ~ -xf /usr/local/share/user_files.tar --no-overwrite-dir \
            || echo "start.sh: unpacking user_files.tar failed" >&2
    fi
fi

# Nested instances share their parent's hostname, so the prompt and terminal title
# (\h) would show the parent's name: use this instance's $D_NAME (set by d_run) there.
# Added once, also to existing homes (unless the .bashrc has it, e.g. from user_files);
# a no-op where D_NAME is the hostname. Only when D_NAME is set (d_run sets it).
if [ -n "${D_NAME:-}" ] && ! grep -q 'D_NAME' ~/.bashrc; then
    cat >> ~/.bashrc <<'EOF'
# Nested instance: show its name ($D_NAME, from d_run) instead of the shared hostname
if [ -n "${D_NAME:-}" ] && [ "$D_NAME" != "$HOSTNAME" ]; then
    PS1=${PS1//\\h/$D_NAME}
fi
EOF
fi

# Fit /etc/subuid, /etc/subgid and newuidmap's caps to this container's ID map (see
# nested-subids). If the ranges changed, the nested storage in this home may have been
# set up with the old ones: podman system migrate picks up the new ones.
if [ -x /usr/local/sbin/nested-subids ]; then
    old=$(cat /etc/subuid /etc/subgid)
    sudo /usr/local/sbin/nested-subids || echo "start.sh: nested-subids failed; nested podman may not work" >&2
    if [ "$old" != "$(cat /etc/subuid /etc/subgid)" ]; then
        podman system migrate 9>&- || echo "start.sh: podman system migrate failed" >&2
    fi
fi

# d_run with d_ssh=1 (VNC_PODMAN_SOCK=1): start the rootless Podman API socket now, after
# nested-subids so the service sees the final ID map, so a host d_podman_remote connection
# keeps working across restarts (the socket is on the tmpfs /tmp). In the foreground (it
# returns once the socket answers): a background job would end `wait -n` below. 9>&-: the
# service must not hold the home lock.
if [ "${VNC_PODMAN_SOCK:-0}" = 1 ] && [ -x /usr/local/bin/vnc-podman-sock ]; then
    /usr/local/bin/vnc-podman-sock start >/dev/null 9>&- \
        || echo "start.sh: vnc-podman-sock failed; d_podman_remote starts it on demand" >&2
fi

# Stage "base" has no VNC: stay up for `podman exec` until stopped (--init passes the
# stop signal on to sleep).
if ! command -v vncserver >/dev/null; then
    echo "start.sh: no vncserver in this image (stage base); waiting" >&2
    exec sleep infinity
fi

vncdir=~/.config/tigervnc
mkdir -p "$vncdir"
# First boot — or a shared home previously booted on X11 and now booted on Wayland
# (wayvnc needs passwd.plain) or gnomewl (grd/d_rdp needs rdp-pass): a password from
# passwd.init (written by d_run) or $VNC_PASSWORD (plain `podman run -e`) rewrites every
# credential file this image uses, so X11, Wayland and RDP logins of a shared home never
# drift apart. -s, not -f: a failed vncpasswd leaves an empty file. Either way the
# clear-text copies go: passwd.init is deleted and VNC_PASSWORD isn't passed on.
pw=
if [ -s "$vncdir/passwd.init" ]; then
    pw=$(cat "$vncdir/passwd.init")
elif [ ! -s "$vncdir/passwd" ]; then
    pw=${VNC_PASSWORD:?no $vncdir/passwd or passwd.init, and VNC_PASSWORD not set}
elif [ -n "${VNC_PASSWORD:-}" ]; then
    pw=$VNC_PASSWORD
fi
if [ -n "$pw" ]; then
    ( umask 077; printf '%s\n' "$pw" | vncpasswd -f > "$vncdir/passwd" )
    # A Wayland desktop's wayvnc logs in with user name + password, and TigerVNC's passwd
    # file keeps only the first 8 characters: keep the whole password for it (vnc-wayland).
    if [ -x /usr/local/bin/vnc-wayland ] || [ -s "$vncdir/passwd.plain" ]; then
        ( umask 077; printf '%s' "$pw" > "$vncdir/passwd.plain" )
    fi
    # gnomewl's RDP login (gnome-remote-desktop, for the bridge and d_rdp) is the VNC
    # password too; without passwd.init/VNC_PASSWORD (nested: a copy of the parent's
    # passwd) vnc-session makes a random one.
    if [ -x /usr/libexec/gnome-remote-desktop-daemon ] || [ -s ~/.config/vnc-desktop/rdp-pass ]; then
        ( umask 077; mkdir -p ~/.config/vnc-desktop && printf '%s' "$pw" > ~/.config/vnc-desktop/rdp-pass )
    fi
fi
rm -f "$vncdir/passwd.init"
unset VNC_PASSWORD pw
# The session comes from the image (/usr/local/bin/vnc-session: an xterm or a desktop),
# so a home works with any image. Write xstartup if it's missing; a customised one is
# left alone.
if [ ! -f "$vncdir/xstartup" ]; then
    printf '%s\n' '#!/bin/sh' 'unset SESSION_MANAGER DBUS_SESSION_BUS_ADDRESS' \
        'exec dbus-launch --exit-with-session /usr/local/bin/vnc-session' > "$vncdir/xstartup"
    chmod +x "$vncdir/xstartup"
fi

# Run the VNC server (in the foreground, -fg) and websockify side by side. If either
# exits — Xvnc crash, or the session ends (logging out, exiting the xterm) — stop the
# other and exit, so the container stops instead of staying "up" with no desktop.
# `podman logs` says which.
_kill_jobs() {
    local p
    for p in $(jobs -p); do kill "$p" 2>/dev/null || true; done
}
trap 'stopping=1; _kill_jobs' TERM INT

# A Wayland desktop (image with vnc-wayland): its compositor and wayvnc on port 5901
# instead of Xvnc :1. Otherwise -desktop: the VNC window title; a nested instance's
# hostname is its parent's.
if [ -x /usr/local/bin/vnc-wayland ]; then
    vnc="vnc-wayland"
    vnc-wayland 9>&- &
else
    vnc="vncserver"
    vncserver :1 -fg -desktop "${D_NAME:-$(hostname)}:1 ($(id -un))" -geometry "${VNC_RESOLUTION:-1440x900}" -depth 24 -localhost no -SecurityTypes VncAuth 9>&- &
fi
vnc_pid=$!

# Browser access: http://localhost:6080/vnc.html, or https://<host>:6080/vnc.html: given a
# certificate, websockify serves both on the one port (it tells them apart by the first
# bytes). HTTPS matters from other machines: browsers give noVNC the Web Crypto API only
# in a secure context (HTTPS or localhost), and noVNC needs it for wayvnc's login
# (labwc). The certificate is ~/.config/vnc-desktop/novnc.{crt,key} if the home has one
# (d_run copies d_novnc_cert/d_novnc_key there: e.g. one the host browser trusts),
# else a self-signed one made on first boot (the browser warns once).
cdir=~/.config/vnc-desktop
if [ -s "$cdir/novnc.crt" ] && [ -s "$cdir/novnc.key" ]; then
    cert=$cdir/novnc.crt key=$cdir/novnc.key
else
    cert=$cdir/novnc-self.crt key=$cdir/novnc-self.key
    if [ ! -s "$cert" ] || [ ! -s "$key" ]; then
        ( umask 077; mkdir -p "$cdir" && openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
            -subj /CN=vnc-desktop -addext "subjectAltName=DNS:$(hostname),DNS:localhost,IP:127.0.0.1" \
            -keyout "$key" -out "$cert" 2>/dev/null ) || rm -f "$cert" "$key"
    fi
fi
tls=()
if [ -s "$cert" ] && [ -s "$key" ]; then
    tls=(--cert="$cert" --key="$key")
else
    echo "start.sh: no certificate for noVNC (no openssl?); HTTP only" >&2
fi
# Listen on [::], which takes IPv4 too (bindv6only is 0), so the published port also
# works over IPv6, e.g. via localhost = ::1; IPv4 only if the container has no IPv6.
listen=6080
if [ -n "$(cat /proc/net/if_inet6 2>/dev/null)" ] && [ "$(cat /proc/sys/net/ipv6/bindv6only 2>/dev/null)" = 0 ]; then
    listen='[::]:6080'
fi
websockify "${tls[@]}" --web=/usr/share/novnc "$listen" 127.0.0.1:5901 9>&- &

rc=0
wait -n -p done_pid || rc=$?
if [ -n "$stopping" ]; then
    echo "start.sh: stop signal received; shutting down" >&2
else
    [ "$done_pid" = "$vnc_pid" ] && what=$vnc || what=websockify
    echo "start.sh: $what exited (status $rc); stopping container" >&2
fi
_kill_jobs
wait || true
exit "$rc"

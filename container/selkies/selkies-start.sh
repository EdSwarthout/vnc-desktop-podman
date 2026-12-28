#!/bin/bash
# selkies-start.sh: dual-mode entrypoint (CMD) for Selkies-enabled images:
#   - Minimal d_target=selkies (VNC_SELKIES_DESKTOP=1): runs `selkies session --desktop`.
#   - Overlaid DE targets (desktops, lxqt, gnome, xfce, kde, labwc, ...):
#       * d_selkies=0 (default): execs /usr/local/bin/sshd-start.sh unchanged.
#       * d_selkies=1 (VNC_DISPLAY_BACKEND=selkies): runs `selkies session --session=...`
#         directly, skipping Xtigervnc/websockify while keeping rootless, zero-secret-leak,
#         sequential shared-home, nested-podman, and Dropbear SSH invariants.
set -euo pipefail

# Helper mode invoked by `selkies session --session=...` once Xvfb/Wayland and audio
# are up: push DISPLAY/XAUTHORITY/WAYLAND_DISPLAY/PULSE_SERVER/XDG_* into dbus-daemon's
# activation environment (selkies starts dbus-daemon before the display server, so
# D-Bus-activated apps like gnome-terminal would otherwise fail with status 10).
if [ "${1:-}" = --run-session ]; then
    shift
    if command -v dbus-update-activation-environment >/dev/null 2>&1; then
        dbus-update-activation-environment --all >/dev/null 2>&1 || true
    fi
    exec "$@"
fi

# Transparent pass-through when Selkies is not selected on an overlaid DE image.
# Must happen before touching $HOME, .home.lock, or ~/.bashrc (sshd-start.sh strips
# ambient caps and chains to start.sh).
if [ "${VNC_SELKIES_DESKTOP:-0}" != 1 ] \
   && [ "${VNC_DISPLAY_BACKEND:-vnc}" != selkies ] \
   && [ -x /usr/local/bin/sshd-start.sh ]; then
    exec /usr/local/bin/sshd-start.sh "$@"
fi

# Clear ambient caps added by `podman run --cap-add=NET_RAW` so bwrap/glycin/GTK work.
if [ "$(awk '/^CapAmb:/ { print $2 }' /proc/self/status)" != 0000000000000000 ]; then
    exec setpriv --inh-caps=-all --ambient-caps=-all "$0" "$@"
fi

SHELL=$(getent passwd "$(id -u)" | cut -d: -f7)
export SHELL=${SHELL:-/bin/bash}

# Strictly sequential home sharing (shared lock with container/start.sh).
# Close fd 9 (9>&-) in every child/background job so only this process holds the lock.
if command -v flock >/dev/null; then
    mkdir -p ~/.config/vnc-desktop
    exec 9<>~/.config/vnc-desktop/.home.lock
    if ! flock -n 9; then
        holder=$(head -n 1 ~/.config/vnc-desktop/.home.lock 2>/dev/null || true)
        echo "selkies-start.sh: home $HOME is already in use${holder:+ by $holder}; refusing concurrent start" >&2
        exit 1
    fi
    printf '%s\n' "${D_NAME:-$(hostname)}" > ~/.config/vnc-desktop/.home.lock
fi

# First-boot home setup (mirrors container/start.sh).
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
            || echo "selkies-start.sh: unpacking user_files.tar failed" >&2
    fi
fi

if [ -n "${D_NAME:-}" ] && ! grep -q 'D_NAME' ~/.bashrc; then
    cat >> ~/.bashrc <<'EOF'
# Nested instance: show its name ($D_NAME, from d_run) instead of the shared hostname
if [ -n "${D_NAME:-}" ] && [ "$D_NAME" != "$HOSTNAME" ]; then
    PS1=${PS1//\\h/$D_NAME}
fi
EOF
fi

# Fit subordinate IDs and newuidmap/newgidmap file caps for nested rootless podman.
if [ -x /usr/local/sbin/nested-subids ]; then
    old=$(cat /etc/subuid /etc/subgid)
    sudo /usr/local/sbin/nested-subids || echo "selkies-start.sh: nested-subids failed; nested podman may not work" >&2
    if [ "$old" != "$(cat /etc/subuid /etc/subgid)" ]; then
        podman system migrate 9>&- || echo "selkies-start.sh: podman system migrate failed" >&2
    fi
fi

# Start rootless Podman API socket when requested with d_ssh=1.
if [ "${VNC_PODMAN_SOCK:-0}" = 1 ] && [ -x /usr/local/bin/vnc-podman-sock ]; then
    /usr/local/bin/vnc-podman-sock start >/dev/null 9>&- \
        || echo "selkies-start.sh: vnc-podman-sock failed; d_podman_remote starts it on demand" >&2
fi

# Password flow (zero secret leakage): keep full password in mode-600 selkies-pass,
# update TigerVNC / wayvnc / RDP credential files so shared homes stay aligned across
# VNC <-> Wayland <-> RDP <-> Selkies switches, and delete passwd.init.
vncdir=~/.config/tigervnc
cdir=~/.config/vnc-desktop
passfile=$cdir/selkies-pass
mkdir -p "$vncdir" "$cdir"
pw=
if [ -s "$vncdir/passwd.init" ]; then
    pw=$(cat "$vncdir/passwd.init")
elif [ -n "${VNC_PASSWORD:-}" ]; then
    pw=$VNC_PASSWORD
fi
if [ -n "$pw" ]; then
    ( umask 077; printf '%s' "$pw" > "$passfile" )
    if command -v vncpasswd >/dev/null 2>&1; then
        ( umask 077; printf '%s\n' "$pw" | vncpasswd -f > "$vncdir/passwd" )
    fi
    if [ -x /usr/local/bin/vnc-wayland ] || [ -s "$vncdir/passwd.plain" ]; then
        ( umask 077; printf '%s' "$pw" > "$vncdir/passwd.plain" )
    fi
    if [ -x /usr/libexec/gnome-remote-desktop-daemon ] || [ -s "$cdir/rdp-pass" ]; then
        ( umask 077; printf '%s' "$pw" > "$cdir/rdp-pass" )
    fi
elif [ ! -s "$passfile" ]; then
    if [ -s "$vncdir/passwd.plain" ]; then
        ( umask 077; cat "$vncdir/passwd.plain" > "$passfile" )
    elif [ -s "$vncdir/passwd" ]; then
        ( umask 077
          openssl enc -d -des-ecb -K e84ad660c4721ae0 -nopad -provider legacy -provider default \
              -in "$vncdir/passwd" 2>/dev/null | tr -d '\0' > "$passfile" ) || rm -f "$passfile"
    fi
fi
rm -f "$vncdir/passwd.init"
unset VNC_PASSWORD pw
if [ ! -s "$passfile" ]; then
    echo "selkies-start.sh: no $passfile (or passwd.init / VNC_PASSWORD) found" >&2
    exit 1
fi

# Dropbear SSH server (matches container/sshd/sshd-start.sh; keys only on port 2222).
if command -v dropbear >/dev/null 2>&1; then
    sshkey=$cdir/sshd/dropbear_ed25519_host_key
    if [ ! -s "$sshkey" ]; then
        ( umask 077; mkdir -p "${sshkey%/*}" && rm -f "$sshkey" \
            && dropbearkey -t ed25519 -f "$sshkey" >/dev/null ) \
            || echo "selkies-start.sh: couldn't make an SSH host key" >&2
    fi
    if [ -s "$sshkey" ]; then
        (
            if [ -f /usr/local/share/vnc-sshd/session-env.sh ]; then
                export VNC_SSH_PATH=$PATH BASH_ENV=/usr/local/share/vnc-sshd/session-env.sh
            fi
            quick=0
            while :; do
                t=$SECONDS
                dropbear -F -E -s -w -g -e -K 15 -p 2222 -r "$sshkey" || true
                if [ $((SECONDS - t)) -lt 10 ]; then quick=$((quick + 1)); else quick=0; fi
                if [ "$quick" -ge 5 ]; then
                    echo "selkies-start.sh: dropbear keeps exiting; giving up (no SSH)" >&2
                    exit 1
                fi
                sleep 3
            done
        ) 9>&- &
    fi
fi

# TLS certificate: reuse noVNC's trusted cert when provided, else self-signed.
if [ -s "$cdir/novnc.crt" ] && [ -s "$cdir/novnc.key" ]; then
    cert=$cdir/novnc.crt
    key=$cdir/novnc.key
else
    cert=$cdir/novnc-self.crt
    key=$cdir/novnc-self.key
    if [ ! -s "$cert" ] || [ ! -s "$key" ]; then
        ( umask 077; mkdir -p "$cdir" && openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
            -subj /CN=vnc-desktop -addext "subjectAltName=DNS:$(hostname),DNS:localhost,IP:127.0.0.1" \
            -keyout "$key" -out "$cert" 2>/dev/null ) || rm -f "$cert" "$key"
    fi
fi
if [ ! -s "$cert" ] || [ ! -s "$key" ]; then
    echo "selkies-start.sh: no TLS certificate available ($cert / $key)" >&2
    exit 1
fi

# Dedicated runtime dir so `selkies session --runtime-dir` never wipes sibling sockets.
base_run=/run/user/$(id -u)
if [ ! -d "$base_run" ] || [ ! -w "$base_run" ]; then
    base_run=/tmp/runtime-$(id -u)
fi
rdir=$base_run/selkies
mkdir -p "$rdir" && chmod 700 "$rdir"

# Ensure X11 socket dir exists for Xvfb / Xwayland inside the container.
if [ ! -d /tmp/.X11-unix ]; then
    mkdir -p /tmp/.X11-unix && chmod 1777 /tmp/.X11-unix || true
fi

# Native GNOME Shell Wayland capture (gnomewl): bypass `selkies session` and hand off
# directly to selkies-gnomewl (starts headless gnome-shell with zero wl_outputs and
# streams it via Selkies' PortalSession::open_mutter). Keeps fd 9 (.home.lock) open.
if [ "${VNC_SELKIES_DESKTOP:-0}" != 1 ] \
   && [ -z "${SELKIES_SESSION:-}" ] \
   && [ -x /usr/local/libexec/vnc-desktop/selkies-gnomewl ]; then
    exec /usr/local/libexec/vnc-desktop/selkies-gnomewl "$rdir" "$cert" "$key" "$passfile"
fi

# Restore LXQt's volume plugin dynamically while Selkies provides PulseAudio. Placed
# beside $rdir (NOT inside $rdir, which `selkies session --runtime-dir` empties at
# start), still ephemeral in /run/user/$UID so switching a shared home back to VNC
# leaves /etc/xdg/lxqt/panel.conf without the broken volume icon.
if [ -f /etc/xdg/lxqt/panel.conf ] && ! grep -q '^plugins=.*volume' /etc/xdg/lxqt/panel.conf; then
    xdg_ov=$base_run/selkies-xdg-config
    rm -rf "$xdg_ov"
    mkdir -p "$xdg_ov/lxqt"
    if [ -f /usr/share/lxqt/panel.conf ] && grep -q '^plugins=.*volume' /usr/share/lxqt/panel.conf; then
        cp /usr/share/lxqt/panel.conf "$xdg_ov/lxqt/panel.conf"
    elif grep -q '^plugins=.*,tray' /etc/xdg/lxqt/panel.conf; then
        sed '/^plugins=/s/,tray/,volume,tray/' /etc/xdg/lxqt/panel.conf > "$xdg_ov/lxqt/panel.conf"
    elif grep -q '^plugins=.*,statusnotifier' /etc/xdg/lxqt/panel.conf; then
        sed '/^plugins=/s/,statusnotifier/,volume,statusnotifier/' /etc/xdg/lxqt/panel.conf > "$xdg_ov/lxqt/panel.conf"
    else
        sed '/^plugins=/s/$/,volume/' /etc/xdg/lxqt/panel.conf > "$xdg_ov/lxqt/panel.conf"
    fi
    export XDG_CONFIG_DIRS="$xdg_ov:${XDG_CONFIG_DIRS:-/etc/xdg}"
fi

# Select Selkies' own desktop shell (--desktop) for d_target=selkies (or explicit
# SELKIES_SESSION=desktop / images without vnc-session), else launch the image's DE.
# Executable session commands run through `--run-session` so dbus-daemon's activation
# environment receives DISPLAY/XAUTHORITY/WAYLAND_DISPLAY/PULSE_SERVER/XDG_* before the
# DE starts (required by D-Bus-activated apps such as gnome-terminal).
if [ "${VNC_SELKIES_DESKTOP:-0}" = 1 ] \
   || [ "${SELKIES_SESSION:-}" = desktop ] \
   || [ ! -x /usr/local/bin/vnc-session ]; then
    session_arg=(--desktop)
else
    sess=${SELKIES_SESSION:-/usr/local/bin/vnc-session}
    if [ -x "$sess" ]; then
        session_arg=(--session="/usr/local/bin/selkies-start.sh --run-session $sess")
    else
        session_arg=(--session="$sess")
    fi
fi

args=(
    session
    --runtime-dir="$rdir"
    "${session_arg[@]}"
    --quarantine-xdg=off
    --public
    --port=6081
    --enable-https=true
    --https-cert="$cert"
    --https-key="$key"
    --basic-auth-user="$(id -un)"
    --basic-auth-password-file="$passfile"
    --enable-resize=true
    --second-screen=true
    --audio-enabled=true
    --microphone-enabled=false
    --webcam-enabled=false
    --video-lossless-still=true
)

stopping=
# shellcheck disable=SC2329  # invoked via trap
_stop() {
    stopping=1
    if [ -n "${spid:-}" ]; then
        kill "$spid" 2>/dev/null || true
    fi
}
trap _stop TERM INT

/usr/local/bin/selkies "${args[@]}" 9>&- &
spid=$!

rc=0
wait "$spid" || rc=$?
if [ -n "$stopping" ]; then
    echo "selkies-start.sh: stop signal received; shutting down" >&2
fi
exit "$rc"
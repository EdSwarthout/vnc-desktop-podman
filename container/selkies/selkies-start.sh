#!/bin/bash
# selkies-start.sh: entrypoint (CMD) for the minimal d_target=selkies image.
# Keeps vnc-desktop-podman's rootless, zero-secret-leakage, sequential shared-home,
# nested-podman, and Dropbear SSH invariants while running `selkies session --desktop`
# (patched XLibre Xvfb or headless Wayland, PulseAudio, selkies-desktop shell/WM) on
# container port 6081 over HTTPS.
set -euo pipefail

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
# update TigerVNC passwd if available so shared homes stay aligned, and delete passwd.init.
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

args=(
    session
    --runtime-dir="$rdir"
    --desktop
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

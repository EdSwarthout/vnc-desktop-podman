#!/bin/bash
# Entrypoint (CMD) of every image (every distro's base stage, and every stage and image
# built on it): the user's SSH server, Dropbear as the container user on port 2222 (d_run
# publishes it with d_ssh=1 on <VNC port>+d_ssh_offset), then the usual
# /usr/local/bin/start.sh (first-boot home; VNC and noVNC, or just waiting in base).
# Without dropbear it only runs start.sh. Set up and checked at build time by sshd-setup.
#
# Dropbear run by a non-root user logs in only that user. Its options here:
#   -F -E   foreground, log to stderr (podman logs)
#   -s -w -g  no password logins (no PAM, no passwords: keys in ~/.ssh/authorized_keys,
#           see d_ssh_enroll), no root
#   -e      pass this process's environment on to sessions, as podman exec does (D_NAME,
#           container, DISPLAY, ...); Dropbear otherwise starts them with a bare one. PATH
#           is still Dropbear's compiled-in one: the container's goes as VNC_SSH_PATH,
#           which session-env.sh (BASH_ENV, /etc/profile.d) puts back.
#   -K 15   keepalive: drop dead connections (a laptop that went to sleep) within a minute
set -e

# As start.sh: drop ambient caps (--cap-add=NET_RAW) first, so dropbear and everything run
# over SSH don't have them either (bwrap refuses to run with them).
if [ "$(awk '/^CapAmb:/ { print $2 }' /proc/self/status)" != 0000000000000000 ]; then
    exec setpriv --inh-caps=-all --ambient-caps=-all "$0" "$@"
fi

if command -v dropbear >/dev/null; then
    # The host key, kept in the home so clients see the same host after a rebuild (none
    # are baked into the image: every instance has its own).
    key=$HOME/.config/vnc-desktop/sshd/dropbear_ed25519_host_key
    if [ ! -s "$key" ]; then
        ( umask 077; mkdir -p "${key%/*}" && rm -f "$key" \
            && dropbearkey -t ed25519 -f "$key" >/dev/null ) \
            || echo "sshd-start: couldn't make an SSH host key" >&2
    fi

    # dropbear in the foreground, restarted if it exits; 5 failures within 10 s of
    # starting give up. Started as a child of this shell, which start.sh replaces:
    # start.sh doesn't wait for it, so it can't stop the container, and it ends with the
    # container. -e passes on this environment: never a VNC password (a plain
    # `podman run -e VNC_PASSWORD`; d_run doesn't put it there).
    if [ -s "$key" ]; then
        (
            unset VNC_PASSWORD
            if [ -f /usr/local/share/vnc-sshd/session-env.sh ]; then
                export VNC_SSH_PATH=$PATH BASH_ENV=/usr/local/share/vnc-sshd/session-env.sh
            fi
            quick=0
            while :; do
                t=$SECONDS
                dropbear -F -E -s -w -g -e -K 15 -p 2222 -r "$key" || true
                if [ $((SECONDS - t)) -lt 10 ]; then quick=$((quick + 1)); else quick=0; fi
                if [ "$quick" -ge 5 ]; then
                    echo "sshd-start: dropbear keeps exiting; giving up (no SSH)" >&2
                    exit 1
                fi
                sleep 3
            done
        ) &
    fi
fi

exec /usr/local/bin/start.sh "$@"

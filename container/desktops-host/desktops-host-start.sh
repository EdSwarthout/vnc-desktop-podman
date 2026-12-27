#!/bin/bash
# Entrypoint (CMD) for d_target=desktops-host (container/desktops-host/):
# Links the host home mount ($VNC_HOST_HOME_MOUNT) at ~/host-home and registers
# GTK/PCManFM-Qt file-manager bookmarks for Host Home and extra host directory mounts
# ($VNC_HOST_MOUNT_TARGETS), while keeping the container desktop's own $HOME isolated
# from the host. Never creates ~/.bashrc so start.sh's first-boot /etc/skel seeding runs.
set -e

if [ "$(awk '/^CapAmb:/ { print $2 }' /proc/self/status)" != 0000000000000000 ]; then
    exec setpriv --inh-caps=-all --ambient-caps=-all "$0" "$@"
fi

_uri_encode_path() {
    local LC_ALL=C p=$1 out='' i c hex
    for ((i = 0; i < ${#p}; i++)); do
        c=${p:i:1}
        case $c in
            [a-zA-Z0-9._~/-]) out+=$c ;;
            *) printf -v hex '%%%02X' "'$c"; out+=$hex ;;
        esac
    done
    printf '%s\n' "$out"
}

_add_bookmark() {
    local path=$1 label=${2:-} bm_file=$HOME/.config/gtk-3.0/bookmarks
    [ -d "$path" ] || return 0
    local enc uri
    enc=$(_uri_encode_path "$path")
    uri="file://$enc"
    mkdir -p "${bm_file%/*}"
    touch "$bm_file"
    if ! awk -v u="$uri" '$1 == u { found = 1; exit } END { exit !found }' "$bm_file" 2>/dev/null; then
        if [ -n "$label" ]; then
            printf '%s %s\n' "$uri" "$label" >> "$bm_file"
        else
            printf '%s\n' "$uri" >> "$bm_file"
        fi
    fi
}

if [ -n "${VNC_HOST_HOME_MOUNT:-}" ] && [ -d "$VNC_HOST_HOME_MOUNT" ] \
   && [ "$VNC_HOST_HOME_MOUNT" != "$HOME" ]; then
    if [ ! -e "$HOME/host-home" ] || [ -L "$HOME/host-home" ]; then
        ln -sfn "$VNC_HOST_HOME_MOUNT" "$HOME/host-home"
    fi
    _add_bookmark "$VNC_HOST_HOME_MOUNT" "Host Home"
fi

if [ -n "${VNC_HOST_MOUNT_TARGETS:-}" ]; then
    IFS=: read -r -a _mount_targets <<< "$VNC_HOST_MOUNT_TARGETS"
    for _t in "${_mount_targets[@]}"; do
        [ -n "$_t" ] && _add_bookmark "$_t"
    done
    unset _mount_targets _t
fi

if [ -x /usr/local/bin/sshd-start.sh ]; then
    exec /usr/local/bin/sshd-start.sh "$@"
fi
exec /usr/local/bin/start.sh "$@"

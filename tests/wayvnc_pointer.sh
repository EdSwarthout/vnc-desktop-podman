#!/bin/bash
# wayvnc_pointer.sh: run inside an instance of a wayvnc desktop (labwc, hyprland), as the
# user (d_exec). Starts a second wayvnc on the output vnc-wayland serves
# (VNC_WAYLAND_SERVE, the image's ENV), without a login, on 127.0.0.1:5999 inside the
# instance only, with its own control socket, then rfb_pointer.py checks that pointer
# moves bring frame updates (the pointer, drawn into the frames by -r, follows the
# mouse). The test wayvnc is stopped again on exit.
set -u
XDG_RUNTIME_DIR=/tmp/runtime-$(id -u)
export XDG_RUNTIME_DIR
serve=${VNC_WAYLAND_SERVE:-wayland-0:}
sock=${serve%%:*} out=${serve#*:}
conf=$(mktemp)
printf '%s\n' use_relative_paths=false > "$conf"
WAYLAND_DISPLAY=$sock wayvnc -r -S "$XDG_RUNTIME_DIR/wayvnc-test.sock" ${out:+-o "$out"} \
    -C "$conf" 127.0.0.1 5999 > /tmp/wayvnc-test.log 2>&1 &
w=$!
trap 'kill "$w" 2>/dev/null; wait "$w" 2>/dev/null; rm -f "$conf"' EXIT
for _ in $(seq 50); do
    python3 -c 'import socket; socket.create_connection(("127.0.0.1", 5999), 1)' 2>/dev/null && break
    kill -0 "$w" 2>/dev/null || { echo "wayvnc_pointer.sh: test wayvnc exited:"; cat /tmp/wayvnc-test.log; exit 1; }
    sleep 0.1
done
python3 "$(dirname "$0")/rfb_pointer.py" 5999

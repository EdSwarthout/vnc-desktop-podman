#!/usr/bin/env python3
# rfb_pointer.py PORT: a minimal RFB client for a VNC server without a login (security
# type None) on 127.0.0.1:PORT, e.g. the test wayvnc that wayvnc_pointer.sh starts. Gets
# a full frame, then moves the pointer in 10 steps and asks for an incremental update
# after each. A server that draws the pointer into its frames (wayvnc -r) must send one
# for (nearly) every move: none means the pointer is stale for VNC clients (invisible or
# jumping), e.g. a compositor using a cursor plane it doesn't redraw for (Hyprland nested
# in labwc with hardware cursors). Exit status 0 if at least 8 of 10 moves got one.
import select, socket, struct, sys, time

s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), 5)


def rx(n):
    b = b""
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError("server closed the connection")
        b += c
    return b


rx(12)
s.sendall(b"RFB 003.008\n")
types = list(rx(rx(1)[0]))
if 1 not in types:
    sys.exit(f"no security type None offered: {types}")
s.sendall(b"\x01")
if struct.unpack(">I", rx(4))[0] != 0:
    sys.exit("security handshake failed")
s.sendall(b"\x01")                                       # ClientInit: shared
hdr = rx(24)
w, h = struct.unpack(">HH", hdr[:4])
bpp = hdr[4] // 8
rx(struct.unpack(">I", hdr[20:24])[0])                   # desktop name
s.sendall(struct.pack(">BxHi", 2, 1, 0))                 # SetEncodings: raw only


def update(incremental, timeout):
    s.sendall(struct.pack(">BBHHHH", 3, incremental, 0, 0, w, h))
    if not select.select([s], [], [], timeout)[0]:
        return None
    if rx(1)[0] != 0:
        sys.exit("unexpected server message")
    rx(1)
    rects = []
    for _ in range(struct.unpack(">H", rx(2))[0]):
        x, y, rw, rh, _enc = struct.unpack(">HHHHi", rx(12))
        rx(rw * rh * bpp)
        rects.append((x, y, rw, rh))
    return rects


update(0, 5)
time.sleep(0.5)
while update(1, 0.3) is not None:                        # drain pending damage
    pass
got = 0
for i in range(10):
    x, y = w * 3 // 4 + i * 10, h * 2 // 3 + (i % 3) * 10
    s.sendall(struct.pack(">BBHH", 5, 0, x, y))
    if update(1, 0.6):
        got += 1
s.close()
print(f"frame updates after {got} of 10 pointer moves ({w}x{h})")
sys.exit(0 if got >= 8 else 1)

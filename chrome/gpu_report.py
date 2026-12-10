#!/usr/bin/env python3
"""Download the plain-text chrome://gpu report (identical to "Download Report to File").

Uses only Python's standard library over Chrome's loopback DevTools WebSocket, so it
works in every browser, desktop, and agent container without Playwright or Node.js.

By default it launches a short-lived browser with a temporary profile on the active
desktop session (or headless if --headless is passed or no DISPLAY/WAYLAND_DISPLAY is
set). Pass --cdp http://127.0.0.1:9222 to attach to an already-running browser started
with d_chrome instead. Extra Chrome flags can be passed after `--`.

Inside an instance:
    python3 chrome/gpu_report.py -o about-gpu.log
    python3 chrome/gpu_report.py -- --use-angle=gl > about-gpu-gl.log

From outside an instance (via env.rc's d_exec, no file copy required):
    d_exec -s -i python3 - < chrome/gpu_report.py > about-gpu.log
    d_exec -s -i python3 - -- --use-angle=gl < chrome/gpu_report.py > about-gpu-gl.log
    d_chrome && d_exec -i python3 - --cdp http://127.0.0.1:9222 < chrome/gpu_report.py > about-gpu.log
"""
import argparse
import base64
import json
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

DEFAULT_BINS = (
    "google-chrome",
    "google-chrome-stable",
    "chromium",
    "google-chrome-canary",
    "helium",
)

REPORT_EXPR = """(() => {
    const iv = document.querySelector('info-view');
    if (!iv || typeof iv.getSelectionText !== 'function') return null;
    const text = iv.getSelectionText(true);
    if (!text) return null;
    const ready = (
        text.includes('Graphics Feature Status') &&
        text.includes('Driver Information') &&
        text.includes('GL_RENDERER') &&
        text.includes('Log Messages')
    );
    return { ready, text };
})()"""


def find_browser(requested):
    if requested:
        path = shutil.which(requested) or (requested if os.path.isfile(requested) else None)
        if not path:
            sys.exit(f"gpu_report.py: browser not found: {requested}")
        return path
    for name in DEFAULT_BINS:
        path = shutil.which(name)
        if path:
            return path
    sys.exit(f"gpu_report.py: no browser found on PATH (tried {', '.join(DEFAULT_BINS)})")


def http_json(url, method="GET", timeout=5.0):
    req = urllib.request.Request(url, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        body = resp.read().decode("utf-8", "replace")
        return json.loads(body) if body else None


class CDPWebSocket:
    """Minimal RFC 6455 text-frame WebSocket client for loopback CDP."""

    def __init__(self, ws_url, timeout=10.0):
        if not ws_url.startswith("ws://"):
            raise ValueError(f"unsupported WebSocket URL: {ws_url}")
        rest = ws_url[len("ws://") :]
        hostport, _, path = rest.partition("/")
        host, _, port_s = hostport.rpartition(":")
        host = host.strip("[]") or "127.0.0.1"
        port = int(port_s) if port_s else 80
        self.sock = socket.create_connection((host, port), timeout=timeout)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        handshake = (
            f"GET /{path} HTTP/1.1\r\n"
            f"Host: {hostport}\r\n"
            f"Upgrade: websocket\r\n"
            f"Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            f"Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(handshake.encode("ascii"))
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("EOF during WebSocket handshake")
            buf += chunk
        header, self.buf = buf.split(b"\r\n\r\n", 1)
        status_line = header.splitlines()[0].decode("ascii", "replace")
        if " 101 " not in status_line:
            raise ConnectionError(f"WebSocket upgrade failed: {status_line}")
        self._next_id = 0

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def _need(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise EOFError("WebSocket closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def _send_frame(self, opcode, payload):
        mask = os.urandom(4)
        hdr = bytearray([0x80 | opcode])
        n = len(payload)
        if n < 126:
            hdr.append(0x80 | n)
        elif n < 65536:
            hdr.append(0x80 | 126)
            hdr.extend(struct.pack("!H", n))
        else:
            hdr.append(0x80 | 127)
            hdr.extend(struct.pack("!Q", n))
        hdr.extend(mask)
        masked = bytes(b ^ mask[i & 3] for i, b in enumerate(payload))
        self.sock.sendall(bytes(hdr) + masked)

    def _recv_message(self):
        fragments = bytearray()
        msg_opcode = None
        while True:
            b0, b1 = self._need(2)
            fin = bool(b0 & 0x80)
            opcode = b0 & 0x0F
            masked = bool(b1 & 0x80)
            length = b1 & 0x7F
            if length == 126:
                length = struct.unpack("!H", self._need(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._need(8))[0]
            mask = self._need(4) if masked else None
            payload = self._need(length)
            if mask:
                payload = bytes(b ^ mask[i & 3] for i, b in enumerate(payload))
            if opcode == 0x8:  # Close
                raise EOFError("WebSocket closed by peer")
            if opcode == 0x9:  # Ping -> Pong
                self._send_frame(0xA, payload)
                continue
            if opcode == 0xA:  # Pong
                continue
            if opcode != 0:
                msg_opcode = opcode
            fragments.extend(payload)
            if fin and msg_opcode == 0x1:
                return json.loads(fragments.decode("utf-8"))

    def call(self, method, params=None):
        self._next_id += 1
        req_id = self._next_id
        self._send_frame(
            0x1,
            json.dumps({"id": req_id, "method": method, "params": params or {}}).encode("utf-8"),
        )
        while True:
            msg = self._recv_message()
            if msg.get("id") == req_id:
                if "error" in msg:
                    raise RuntimeError(f"CDP {method} failed: {msg['error']}")
                return msg.get("result", {})


def extract_gpu_report(cdp_base, target_id, initial_ws_url, timeout):
    deadline = time.monotonic() + timeout
    with CDPWebSocket(initial_ws_url, timeout=min(timeout, 10.0)) as ws:
        ws.call("Page.navigate", {"url": "chrome://gpu"})

    # Navigating from about:blank to chrome://gpu swaps to a privileged WebUI target/socket.
    gpu_ws_url = None
    while time.monotonic() < deadline:
        targets = http_json(f"{cdp_base}/json/list") or []
        match = next(
            (t for t in targets if t.get("id") == target_id and "gpu" in t.get("url", "")),
            None,
        ) or next(
            (t for t in targets if t.get("type") == "page" and t.get("url", "").startswith("chrome://gpu")),
            None,
        )
        if match and match.get("webSocketDebuggerUrl"):
            gpu_ws_url = match["webSocketDebuggerUrl"]
            break
        time.sleep(0.1)

    if not gpu_ws_url:
        raise TimeoutError("timed out waiting for chrome://gpu WebUI target")

    last_ready_text = None
    fallback_text = None
    with CDPWebSocket(gpu_ws_url, timeout=min(timeout, 10.0)) as ws:
        while time.monotonic() < deadline:
            res = ws.call("Runtime.evaluate", {"expression": REPORT_EXPR, "returnByValue": True})
            val = res.get("result", {}).get("value")
            if isinstance(val, dict) and val.get("text"):
                fallback_text = val["text"]
                if val.get("ready"):
                    # Wait for one matching consecutive poll so async Dawn/log IPCs settle.
                    if last_ready_text is not None and len(val["text"]) == len(last_ready_text):
                        return val["text"]
                    last_ready_text = val["text"]
                    time.sleep(0.2)
                    continue
            time.sleep(0.1)

    if last_ready_text or fallback_text:
        return last_ready_text or fallback_text
    raise TimeoutError("timed out waiting for chrome://gpu info-view report")


def run_attached(cdp_url, keep_tab, timeout):
    base = cdp_url.rstrip("/")
    try:
        http_json(f"{base}/json/version")
    except (OSError, urllib.error.URLError) as exc:
        sys.exit(f"gpu_report.py: cannot reach Chrome DevTools at {base} (start with d_chrome): {exc}")

    try:
        tab = http_json(f"{base}/json/new?about:blank", method="PUT")
    except urllib.error.HTTPError as exc:
        if exc.code == 405:
            tab = http_json(f"{base}/json/new?about:blank", method="GET")
        else:
            raise
    tab_id = tab["id"]
    try:
        return extract_gpu_report(base, tab_id, tab["webSocketDebuggerUrl"], timeout)
    finally:
        if not keep_tab:
            try:
                urllib.request.urlopen(f"{base}/json/close/{tab_id}", timeout=3.0).read()
            except OSError:
                pass


def run_self_launched(browser_bin, headless, extra_args, timeout):
    has_display = bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))
    use_headless = headless or not has_display

    with tempfile.TemporaryDirectory(prefix="chrome-gpu-report-", ignore_cleanup_errors=True) as td:
        cmd = [
            browser_bin,
            "--no-sandbox",
            "--no-first-run",
            "--no-default-browser-check",
            f"--user-data-dir={td}",
            "--remote-debugging-port=0",
        ]
        if use_headless and not any(a.startswith("--headless") for a in extra_args):
            cmd.append("--headless=new")
        cmd.extend(extra_args)
        cmd.append("about:blank")

        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        try:
            deadline = time.monotonic() + timeout
            port = None
            port_file = os.path.join(td, "DevToolsActivePort")
            while time.monotonic() < deadline:
                if proc.poll() is not None:
                    err = (proc.stderr.read() if proc.stderr else "").strip()
                    sys.exit(
                        f"gpu_report.py: browser exited with status {proc.returncode}"
                        + (f":\n{err}" if err else "")
                    )
                if os.path.exists(port_file):
                    lines = open(port_file, encoding="utf-8").read().splitlines()
                    if len(lines) >= 2 and lines[0].isdigit():
                        port = int(lines[0])
                        break
                time.sleep(0.1)

            if port is None:
                sys.exit("gpu_report.py: timed out waiting for DevToolsActivePort")

            base = f"http://127.0.0.1:{port}"
            page = None
            while time.monotonic() < deadline:
                try:
                    targets = http_json(f"{base}/json/list") or []
                    page = next((t for t in targets if t.get("type") == "page"), None)
                    if page and page.get("webSocketDebuggerUrl"):
                        break
                except OSError:
                    pass
                time.sleep(0.1)

            if not page:
                sys.exit("gpu_report.py: no initial page target exposed on DevTools port")

            remaining = max(2.0, deadline - time.monotonic())
            return extract_gpu_report(base, page["id"], page["webSocketDebuggerUrl"], remaining)
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5.0)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=2.0)


def main(argv=None):
    raw_argv = list(sys.argv[1:] if argv is None else argv)
    if "--" in raw_argv:
        sep = raw_argv.index("--")
        our_argv, extra_chrome_args = raw_argv[:sep], raw_argv[sep + 1 :]
    else:
        our_argv, extra_chrome_args = raw_argv, []

    ap = argparse.ArgumentParser(
        description=(__doc__ or "").splitlines()[0],
        epilog="Pass extra Chrome flags after `--` (self-launch mode only), e.g. `-- --use-angle=gl`.",
    )
    ap.add_argument("-o", "--output", default="-", help="output file path (default: stdout)")
    ap.add_argument(
        "--cdp",
        metavar="URL",
        help="attach to a running Chrome DevTools endpoint (e.g. http://127.0.0.1:9222 from d_chrome)",
    )
    ap.add_argument(
        "--bin",
        metavar="BROWSER",
        help="browser executable for self-launch mode (default: google-chrome or chromium)",
    )
    ap.add_argument(
        "--headless",
        action="store_true",
        help="launch with --headless=new (auto-enabled when DISPLAY and WAYLAND_DISPLAY are unset)",
    )
    ap.add_argument(
        "--keep",
        action="store_true",
        help="in --cdp mode, leave the chrome://gpu tab open",
    )
    ap.add_argument(
        "--timeout",
        type=float,
        default=20.0,
        help="seconds to wait for chrome://gpu report (default: %(default)s)",
    )
    args = ap.parse_args(our_argv)

    if args.cdp:
        if extra_chrome_args:
            ap.error("extra Chrome flags after `--` cannot be used with --cdp (browser is already running)")
        report = run_attached(args.cdp, args.keep, args.timeout)
    else:
        browser_bin = find_browser(args.bin)
        report = run_self_launched(browser_bin, args.headless, extra_chrome_args, args.timeout)

    text = report if report.endswith("\n") else report + "\n"
    if args.output == "-":
        sys.stdout.write(text)
    else:
        with open(args.output, "w", encoding="utf-8") as f:
            f.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())

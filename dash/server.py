#!/usr/bin/env python3
"""Phone dashboard server for ETS2.

The telemetry plugin inside the game sends one JSON line per update over UDP to
127.0.0.1:30101. This server keeps the latest one and serves, on the local
network (port 8800 by default):

  /             the dashboard page (web/index.html)
  /events       Server-Sent Events stream of the latest telemetry
  /state        the latest telemetry as JSON
  /tiles/...    map tiles (.pmtiles, with HTTP Range support)
  /info         the URL phones should open (used by the launcher for its QR)

usage: server.py [--port 8800] [--udp 30101]
"""
import argparse
import json
import mimetypes
import os
import socket
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.abspath(__file__))
WEB = os.path.join(ROOT, "web")
TILES = os.path.join(ROOT, "tiles")

latest = {"raw": b'{"v":0}', "at": 0.0}
changed = threading.Condition()


def lan_ip():
    """The Mac's address on the local network (what the phone should open)."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))  # no packet is sent; just picks the route
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def udp_loop(port):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.bind(("127.0.0.1", port))
    while True:
        data, _ = sock.recvfrom(65535)
        with changed:
            latest["raw"] = data
            latest["at"] = time.time()
            changed.notify_all()


class Handler(BaseHTTPRequestHandler):
    server_version = "dash/1"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        # Note only visitors from other devices (the phone), to see if it ever arrives.
        if self.client_address[0] not in ("127.0.0.1", lan_ip()):
            print("%s %s %s" % (time.strftime("%H:%M:%S"), self.client_address[0], fmt % args), flush=True)

    def send_bytes(self, body, ctype, status=200, extra=None):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-cache")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def state_json(self):
        age = time.time() - latest["at"] if latest["at"] else -1
        return b'{"age":%.2f,"t":%s}' % (age, latest["raw"])

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/events":
            return self.events()
        if path == "/state":
            return self.send_bytes(self.state_json(), "application/json")
        if path == "/info":
            info = {"url": "http://%s:%d/" % (lan_ip(), self.server.server_port),
                    "age": time.time() - latest["at"] if latest["at"] else -1}
            return self.send_bytes(json.dumps(info).encode(), "application/json")
        if path.startswith("/tiles/"):
            return self.file(os.path.join(TILES, os.path.basename(path)), ranged=True)
        if path == "/":
            path = "/index.html"
        full = os.path.normpath(os.path.join(WEB, path.lstrip("/")))
        if not full.startswith(WEB + os.sep):
            return self.send_bytes(b"no", "text/plain", 403)
        return self.file(full)

    def file(self, full, ranged=False):
        if not os.path.isfile(full):
            return self.send_bytes(b"not found", "text/plain", 404)
        size = os.path.getsize(full)
        ctype = mimetypes.guess_type(full)[0] or "application/octet-stream"
        if full.endswith(".pmtiles"):
            ctype = "application/octet-stream"
        rng = self.headers.get("Range") if ranged else None
        if rng and rng.startswith("bytes="):
            start_s, _, end_s = rng[6:].partition("-")
            start = int(start_s) if start_s else max(0, size - int(end_s))
            end = int(end_s) if (end_s and start_s) else size - 1
            end = min(end, size - 1)
            if start > end:
                return self.send_bytes(b"", ctype, 416, {"Content-Range": "bytes */%d" % size})
            with open(full, "rb") as f:
                f.seek(start)
                body = f.read(end - start + 1)
            return self.send_bytes(body, ctype, 206, {
                "Content-Range": "bytes %d-%d/%d" % (start, end, size),
                "Accept-Ranges": "bytes"})
        with open(full, "rb") as f:
            body = f.read()
        return self.send_bytes(body, ctype, 200, {"Accept-Ranges": "bytes"} if ranged else None)

    def events(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()
        last_sent = None
        try:
            while True:
                with changed:
                    changed.wait(timeout=1.0)
                    raw = latest["raw"]
                if raw is last_sent:
                    # no new data: a heartbeat so the page can show "game closed"
                    self.wfile.write(b"data: " + self.state_json() + b"\n\n")
                else:
                    self.wfile.write(b"data: " + self.state_json() + b"\n\n")
                    last_sent = raw
                self.wfile.flush()
                time.sleep(0.04)  # at most ~25 updates a second per phone
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8800)
    ap.add_argument("--udp", type=int, default=30101)
    a = ap.parse_args()
    threading.Thread(target=udp_loop, args=(a.udp,), daemon=True).start()
    srv = ThreadingHTTPServer(("0.0.0.0", a.port), Handler)
    srv.daemon_threads = True
    print("dash: open http://%s:%d/ on the phone" % (lan_ip(), a.port), flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()

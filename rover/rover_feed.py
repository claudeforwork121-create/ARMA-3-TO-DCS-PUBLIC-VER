#!/usr/bin/env python3
"""ROVER feed: the DCS pilot's targeting pod (A-10C) or TADS (AH-64D) picture, live, for the
people on the ground (docs/design/rover.md).

Runs on the DCS pilot's PC, next to DCS. DCS draws the MFD that shows the pod picture as an
"exported viewport" in a fixed corner of its window (dcs/MonitorSetup/ArmaBridge_ROVER.lua).
This grabs that corner a few times a second, makes a small JPEG, and:
  - sends it to the Arma server's bridge DLL (`--bridge host:port`, the port in rover.json),
    which passes it to every Arma player with the ROVER screen open;
  - serves it on this PC's network (`--http 8090`): http://<this-pc>:8090/ shows it in any browser
    (a phone, a tablet, a second screen), /pod.mjpg is the stream, /pod.jpg the latest frame.

    python rover_feed.py --preset right-mfcd --callsign "HAWG 11" --bridge 192.168.1.30:7781 --http 8090

Presets match ArmaBridge_ROVER.lua's layout (bottom-left of the DCS window, 512 x 512 each):
  left-mfcd, right-mfcd (A-10C)        plt-lmpd, plt-rmpd (AH-64D pilot)
or give --region x,y,w,h in screen pixels. --demo sends a moving test picture instead (no DCS).

Needs: Pillow, and mss for the screen grab (pip install pillow mss). Untested on a real PC.
"""
import argparse
import io
import math
import socket
import struct
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAGIC = b"ROV1"
HEADER = struct.Struct("<4sIHHI")      # magic, seq, width, height, jpeg length
MAX_JPEG = 256 * 1024
EXPORT = 512                            # exported viewport size in ArmaBridge_ROVER.lua
# slot index along the bottom-left row of the DCS window, per preset
PRESETS = {"left-mfcd": 0, "right-mfcd": 1, "plt-lmpd": 0, "plt-rmpd": 1}


def pack_frame(seq, w, h, jpeg):
    if len(jpeg) > MAX_JPEG:
        raise ValueError("frame too big")
    return HEADER.pack(MAGIC, seq, w, h, len(jpeg)) + jpeg


def preset_region(name, screen_h):
    i = PRESETS[name]
    return (i * EXPORT, screen_h - EXPORT, EXPORT, EXPORT)


class Frames:
    """The latest JPEG, for the HTTP clients; new_frame wakes the MJPEG streams."""

    def __init__(self):
        self.jpeg = b""
        self.seq = 0
        self.cond = threading.Condition()

    def put(self, jpeg):
        with self.cond:
            self.jpeg = jpeg
            self.seq += 1
            self.cond.notify_all()

    def wait_next(self, after, timeout=2.0):
        with self.cond:
            self.cond.wait_for(lambda: self.seq != after, timeout=timeout)
            return self.seq, self.jpeg


VIEWER = b"""<!doctype html><html><head><meta name=viewport content="width=device-width">
<title>ROVER</title><style>body{margin:0;background:#000;display:flex;align-items:center;justify-content:center;height:100vh}
img{max-width:100vw;max-height:100vh;image-rendering:pixelated}</style></head>
<body><img src="/pod.mjpg" alt="ROVER"></body></html>"""


def make_handler(frames):
    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def do_GET(self):
            if self.path in ("/", "/index.html"):
                self._send(200, "text/html", VIEWER)
            elif self.path.startswith("/pod.jpg"):
                if not frames.jpeg:
                    self._send(503, "text/plain", b"no picture yet")
                else:
                    self._send(200, "image/jpeg", frames.jpeg)
            elif self.path.startswith("/pod.mjpg"):
                self.send_response(200)
                self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=rover")
                self.send_header("Cache-Control", "no-cache")
                self.end_headers()
                seq = -1
                try:
                    while True:
                        seq, jpeg = frames.wait_next(seq)
                        if not jpeg:
                            continue
                        self.wfile.write(b"--rover\r\nContent-Type: image/jpeg\r\nContent-Length: %d\r\n\r\n" % len(jpeg) + jpeg + b"\r\n")
                        self.wfile.flush()
                except (BrokenPipeError, ConnectionResetError, OSError):
                    return
            else:
                self._send(404, "text/plain", b"not here")

        def _send(self, code, ctype, body):
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(body)

    return H


class BridgeLink:
    """TCP to the Arma server's bridge DLL. Reconnects every 3 s; a frame that can't go is dropped."""

    def __init__(self, addr):
        host, _, port = addr.partition(":")
        self.addr = (host, int(port or 7781))
        self.sock = None
        self.next_try = 0.0
        self.sent = 0

    def send(self, data):
        if self.sock is None:
            if time.time() < self.next_try:
                return False
            self.next_try = time.time() + 3
            try:
                self.sock = socket.create_connection(self.addr, timeout=2)
                self.sock.settimeout(1.0)
                print(f"  connected to the bridge at {self.addr[0]}:{self.addr[1]}")
            except OSError:
                self.sock = None
                return False
        try:
            self.sock.sendall(data)
            self.sent += 1
            return True
        except OSError:
            try:
                self.sock.close()
            except OSError:
                pass
            self.sock = None
            return False


def encode(img, size, quality, callsign):
    """PIL image -> small JPEG with the callsign and UTC time burned in, like a ROVER display."""
    from PIL import ImageDraw
    im = img.convert("RGB").resize(size)
    d = ImageDraw.Draw(im)
    label = f"{callsign}  {time.strftime('%H:%M:%SZ', time.gmtime())}"
    d.rectangle([0, size[1] - 14, 8 + 6 * len(label), size[1]], fill=(0, 0, 0))
    d.text((4, size[1] - 13), label, fill=(255, 255, 255))
    b = io.BytesIO()
    im.save(b, "JPEG", quality=quality)
    return b.getvalue()


def demo_frame(t, w=512, h=512):
    """A moving white-hot test picture: a 'vehicle' driving round, crosshairs, so the chain can be
    tested with no DCS."""
    from PIL import Image, ImageDraw
    im = Image.new("L", (w, h), 40)
    d = ImageDraw.Draw(im)
    for k in range(0, w, 64):
        d.line([(k, 0), (k + 80, h)], fill=55)
    cx, cy = w / 2 + 150 * math.cos(t / 3), h / 2 + 100 * math.sin(t / 3)
    d.rectangle([cx - 14, cy - 8, cx + 14, cy + 8], fill=235)
    d.line([(w / 2 - 30, h / 2), (w / 2 + 30, h / 2)], fill=200)
    d.line([(w / 2, h / 2 - 30), (w / 2, h / 2 + 30)], fill=200)
    return im


def grabber(region):
    import mss
    from PIL import Image
    sct = mss.mss()
    box = {"left": region[0], "top": region[1], "width": region[2], "height": region[3]}

    def grab():
        s = sct.grab(box)
        return Image.frombytes("RGB", s.size, s.rgb)

    return grab


def run(a, grab=None, stop=None):
    frames = Frames()
    if a.http:
        srv = ThreadingHTTPServer(("0.0.0.0", a.http), make_handler(frames))
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        print(f"  ROVER in a browser: http://<this PC's address>:{a.http}/")
    link = BridgeLink(a.bridge) if a.bridge else None
    if grab is None:
        if a.demo:
            t0 = time.time()
            grab = lambda: demo_frame(time.time() - t0)   # noqa: E731
        else:
            region = a.region
            if region is None:
                import mss
                with mss.mss() as m:
                    region = preset_region(a.preset, m.monitors[1]["height"])
            print(f"  grabbing screen region {region}")
            grab = grabber(region)
    w, h = a.size
    seq = 0
    period = 1.0 / a.fps
    nxt = time.time()
    while not (stop and stop.is_set()):
        jpeg = encode(grab(), (w, h), a.quality, a.callsign)
        seq += 1
        frames.put(jpeg)
        if link:
            link.send(pack_frame(seq, w, h, jpeg))
        nxt += period
        time.sleep(max(0.0, nxt - time.time()))
    return frames, link


def parse(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--preset", default="right-mfcd", choices=sorted(PRESETS))
    ap.add_argument("--region", type=lambda s: tuple(int(v) for v in s.split(",")), help="x,y,w,h in screen pixels")
    ap.add_argument("--callsign", default="HAWG 11")
    ap.add_argument("--bridge", help="the Arma server's address and ROVER port, e.g. 192.168.1.30:7781")
    ap.add_argument("--http", type=int, default=8090, help="0 = no browser stream")
    ap.add_argument("--fps", type=float, default=4.0)
    ap.add_argument("--size", type=lambda s: tuple(int(v) for v in s.split("x")), default=(320, 320), help="e.g. 320x320")
    ap.add_argument("--quality", type=int, default=55)
    ap.add_argument("--demo", action="store_true", help="a moving test picture instead of the screen")
    a = ap.parse_args(argv)
    if not 0.5 <= a.fps <= 15:
        ap.error("--fps 0.5 to 15")
    return a


if __name__ == "__main__":
    try:
        run(parse())
    except KeyboardInterrupt:
        sys.exit(0)

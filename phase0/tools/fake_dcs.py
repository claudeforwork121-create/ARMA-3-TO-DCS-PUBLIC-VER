#!/usr/bin/env python3
"""Phase 0 / Test 6: pretend to be DCS. Sends `jet` datagrams to the Arma extension.

The jet circles a point given in ARMA coordinates (the spike skips the coordinate
transform), with optional jitter and packet loss so you can see how the Arma side copes.

Usage (on the PC running Arma, Python 3.8+, no extra packages):
    python fake_dcs.py --cx 3500 --cy 3500
    python fake_dcs.py --cx 3500 --cy 3500 --jitter-ms 40 --drop 0.05
    python fake_dcs.py --cx 3500 --cy 3500 --heli      (Apache: 600 m circle, 35 m/s, 40 m up)

Run it once per aircraft (with and without --heli), with BT6_heli set to match in Arma.

Get --cx/--cy by standing where you want the circle centre and running
    copyToClipboard str getPosASL player
in the Arma debug console.
"""
import argparse
import json
import math
import random
import socket
import time


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=49500)
    ap.add_argument("--cx", type=float, required=True, help="circle centre, Arma x (east)")
    ap.add_argument("--cy", type=float, required=True, help="circle centre, Arma y (north)")
    ap.add_argument("--radius", type=float, default=2000.0)
    ap.add_argument("--speed", type=float, default=150.0, help="m/s")
    ap.add_argument("--agl", type=float, default=500.0)
    ap.add_argument("--rate", type=float, default=30.0, help="packets per second")
    ap.add_argument("--jitter-ms", type=float, default=0.0, help="random extra delay per packet")
    ap.add_argument("--drop", type=float, default=0.0, help="fraction of packets to drop, 0-1")
    ap.add_argument("--heli", action="store_true", help="fly like the Apache: low, slow, tight circle (radius/speed/agl not given)")
    args = ap.parse_args()
    if args.heli:
        defaults = {"radius": 2000.0, "speed": 150.0, "agl": 500.0}
        for k, v in (("radius", 600.0), ("speed", 35.0), ("agl", 40.0)):
            if getattr(args, k) == defaults[k]:
                setattr(args, k, v)
    print(f"fake DCS: {'AH-64D' if args.heli else 'A-10C'} profile, circle {args.radius:.0f} m at {args.speed:.0f} m/s, {args.agl:.0f} m up, "
          f"{args.rate:.0f}/s, jitter {args.jitter_ms:.0f} ms, drop {args.drop:.0%}")

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    omega = args.speed / args.radius                       # rad/s
    bank = math.degrees(math.atan(args.speed ** 2 / (args.radius * 9.81)))
    t0 = time.time()
    seq = 0
    sent = dropped = 0
    next_print = t0 + 2

    print(f"Sending to {args.host}:{args.port} at {args.rate} Hz. Ctrl+C to stop.")
    try:
        while True:
            now = time.time()
            a = omega * (now - t0)
            x = args.cx + args.radius * math.sin(a)
            y = args.cy + args.radius * math.cos(a)
            vx = args.speed * math.cos(a)
            vy = -args.speed * math.sin(a)
            hdg = (math.degrees(math.atan2(vx, vy)) + 360) % 360
            seq += 1
            msg = {
                "t": "jet", "seq": seq, "ts": now,
                "x": round(x, 2), "y": round(y, 2), "agl": args.agl,
                "hdg": round(hdg, 3), "pitch": 0.0, "bank": round(bank, 3),
                "vel": [round(vx, 2), round(vy, 2), 0.0],
            }
            if random.random() >= args.drop:
                if args.jitter_ms > 0:
                    time.sleep(random.uniform(0, args.jitter_ms) / 1000.0)
                sock.sendto(json.dumps(msg).encode(), (args.host, args.port))
                sent += 1
            else:
                dropped += 1
            if now >= next_print:
                print(f"seq {seq}  sent {sent}  dropped {dropped}")
                next_print = now + 2
            # schedule from t0 so jitter doesn't slow the average rate
            target = t0 + seq / args.rate
            time.sleep(max(0.0, target - time.time()))
    except KeyboardInterrupt:
        print(f"\nstopped: sent {sent}, dropped {dropped}")


if __name__ == "__main__":
    main()

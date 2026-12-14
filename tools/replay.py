#!/usr/bin/env python3
"""Record, replay and fake DCS -> Arma bridge traffic (Phase 1 test tool).

    record   python3 replay.py record --port 49500 --out run.jsonl
    play     python3 replay.py play run.jsonl --host 127.0.0.1 --port 49500 --speed 1
    attack   python3 replay.py attack --tx 8000 --ty 8000 --weapon GBU_12 [--out a.jsonl] [--send]

`attack` builds a whole synthetic CAS pass with no DCS: hello, a jet running in
from an IP heading at 300 kt, a release, the bomb falling (wpos at 10 Hz) and the
impact near the target (Arma x,y). Use it to test the Arma side (impacts, logs,
scoring) while DCS is unavailable, or to make repeatable regression runs.

Standard library only.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import random
import socket
import sys
import time
from typing import Dict, Iterator, List, Optional, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bridge_transform as bt  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
G = 9.81


def load_tf(path: Optional[str]) -> "bt.Transform":
    return bt.Transform.load(path or os.path.join(ROOT, "config", "transform.json"))


# --------------------------------------------------------------------------- record / play


def record(port: int, out: str, seconds: Optional[float]) -> int:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("0.0.0.0", port))
    s.settimeout(0.5)
    t0 = time.monotonic()
    n = 0
    with open(out, "w", encoding="utf-8") as f:
        try:
            while seconds is None or time.monotonic() - t0 < seconds:
                try:
                    data = s.recv(4096)
                except socket.timeout:
                    continue
                f.write(json.dumps({"rt": round(time.monotonic() - t0, 4), "msg": data.decode("utf-8", "replace")}) + "\n")
                n += 1
        except KeyboardInterrupt:
            pass
    s.close()
    return n


def read_jsonl(path: str) -> List[Tuple[float, str]]:
    out = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.strip():
                r = json.loads(line)
                out.append((float(r["rt"]), r["msg"]))
    return out


def play(items: List[Tuple[float, str]], host: str, port: int, speed: float = 1.0) -> int:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    t0 = time.monotonic()
    n = 0
    for rt, msg in items:
        if speed > 0:
            wait = rt / speed - (time.monotonic() - t0)
            if wait > 0:
                time.sleep(wait)
        s.sendto(msg.encode("utf-8"), (host, port))
        n += 1
    s.close()
    return n


# --------------------------------------------------------------------------- synthetic attack


def attack(tf: "bt.Transform", tx: float, ty: float, weapon: str = "GBU_12", run_in_hdg: float = 270.0,
           alt_agl: float = 3000.0, speed_ms: float = 155.0, error_m: float = 5.0, seed: int = 1,
           rate: float = 30.0) -> List[Tuple[float, str]]:
    """Messages (relative time, json) for one level release that lands near (tx, ty)."""
    rng = random.Random(seed)
    h = math.radians(run_in_hdg)
    ux, uy = math.sin(h), math.cos(h)                  # Arma unit vector along the run-in
    t_fall = math.sqrt(2 * alt_agl / G)                # no drag: crude but repeatable
    throw = speed_ms * t_fall
    rel = (tx - ux * throw, ty - uy * throw)           # release point
    lead = 60.0                                        # seconds of flying before release
    start = (rel[0] - ux * speed_ms * lead, rel[1] - uy * speed_ms * lead)
    seq = 0
    msgs: List[Tuple[float, str]] = []

    def emit(t: float, d: Dict) -> None:
        nonlocal seq
        seq += 1
        d.update(seq=seq, ts=round(1000 + t, 3))
        msgs.append((round(t, 4), json.dumps(d, separators=(",", ":"))))

    def ll(x: float, y: float) -> Tuple[float, float]:
        return tf.arma_to_dcs(x, y)

    # convert Arma run-in heading to true heading at the target
    lat_t, lon_t = ll(tx, ty)
    conv = (tf.heading_dcs_to_arma(lat_t, lon_t, 0.0) + 180) % 360 - 180   # Arma heading of true north
    true_hdg = run_in_hdg - conv
    vn, ve = speed_ms * math.cos(math.radians(true_hdg)), speed_ms * math.sin(math.radians(true_hdg))
    emit(0.0, {"t": "hello", "ver": "1", "map": "Caucasus", "pilot": "replay", "airframe": "A-10C_2"})
    t_end = lead + t_fall + 15
    t = 0.0
    wid = 4242
    dropped = False
    last_w = None
    while t <= t_end:
        x, y = start[0] + ux * speed_ms * t, start[1] + uy * speed_ms * t
        la, lo = ll(x, y)
        emit(t, {"t": "jet", "lat": round(la, 7), "lon": round(lo, 7), "agl": alt_agl, "hdg": round(math.radians(true_hdg % 360), 5),
                 "pitch": 0.0, "bank": 0.0, "vel": [round(vn, 2), round(ve, 2), 0.0], "gear": 0, "flaps": 0, "ab": 0})
        if not dropped and t >= lead:
            dropped = True
            emit(t, {"t": "wshot", "id": wid, "type": weapon, "cat": "bomb", "lat": round(la, 7), "lon": round(lo, 7), "agl": alt_agl})
        if dropped and int(t * rate) % int(rate / 10) == 0:
            tf_ = t - lead
            if tf_ <= t_fall:
                wx, wy = rel[0] + ux * speed_ms * tf_, rel[1] + uy * speed_ms * tf_
                wz = alt_agl - 0.5 * G * tf_ * tf_
                wla, wlo = ll(wx, wy)
                last_w = (wx, wy)
                emit(t, {"t": "wpos", "id": wid, "lat": round(wla, 7), "lon": round(wlo, 7), "agl": round(wz, 1),
                         "vel": [round(vn, 2), round(ve, 2), round(-G * tf_, 2)]})
            elif last_w is not None:
                ex, ey = tx + rng.gauss(0, error_m), ty + rng.gauss(0, error_m)
                ela, elo = ll(ex, ey)
                emit(t, {"t": "wimp", "id": wid, "type": weapon, "lat": round(ela, 7), "lon": round(elo, 7)})
                last_w = None
        t += 1.0 / rate
    return msgs


def main(argv: Optional[List[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("record"); r.add_argument("--port", type=int, default=49500); r.add_argument("--out", required=True); r.add_argument("--seconds", type=float)
    p = sub.add_parser("play"); p.add_argument("file"); p.add_argument("--host", default="127.0.0.1"); p.add_argument("--port", type=int, default=49500); p.add_argument("--speed", type=float, default=1.0)
    a = sub.add_parser("attack")
    a.add_argument("--tx", type=float, required=True); a.add_argument("--ty", type=float, required=True)
    a.add_argument("--weapon", default="GBU_12"); a.add_argument("--hdg", type=float, default=270.0)
    a.add_argument("--alt", type=float, default=3000.0); a.add_argument("--error", type=float, default=5.0)
    a.add_argument("--transform"); a.add_argument("--out"); a.add_argument("--send", action="store_true")
    a.add_argument("--host", default="127.0.0.1"); a.add_argument("--port", type=int, default=49500); a.add_argument("--speed", type=float, default=1.0)
    args = ap.parse_args(argv)
    if args.cmd == "record":
        print(f"recorded {record(args.port, args.out, args.seconds)} datagrams")
    elif args.cmd == "play":
        print(f"sent {play(read_jsonl(args.file), args.host, args.port, args.speed)} datagrams")
    else:
        msgs = attack(load_tf(args.transform), args.tx, args.ty, args.weapon, args.hdg, args.alt, error_m=args.error)
        if args.out:
            with open(args.out, "w", encoding="utf-8") as f:
                for rt, m in msgs:
                    f.write(json.dumps({"rt": rt, "msg": m}) + "\n")
            print(f"wrote {len(msgs)} messages to {args.out}")
        if args.send:
            print(f"sent {play(msgs, args.host, args.port, args.speed)} datagrams")
        if not args.out and not args.send:
            print(f"{len(msgs)} messages; use --out and/or --send")
    return 0


if __name__ == "__main__":
    sys.exit(main())

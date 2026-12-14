#!/usr/bin/env python3
"""Write core/tests/fixtures/cross_check.json: a transform plus points converted by the
Python implementation. The Rust test (core/tests/cross_check.rs) must reproduce every
point to within 1 mm, so the two implementations can't drift apart.

Re-run after changing either implementation:  python gen_fixtures.py
"""
import json
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bridge_transform as bt  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "core", "tests", "fixtures", "cross_check.json")


def main() -> None:
    zone, oe, on = bt.box_origin(41.985, 44.115, 16000)
    t = bt.Transform(zone, oe, on, model="affine",
                     affine=((1.0003, -0.0008, 12.0), (0.0009, 0.9995, -7.0)),
                     notes="cross-check fixture, not a real calibration")
    rnd = random.Random(42)
    to_arma, to_dcs = [], []
    for _ in range(200):
        lat = rnd.uniform(41.90, 42.07)
        lon = rnd.uniform(44.00, 44.22)
        x, y = t.dcs_to_arma(lat, lon)
        to_arma.append([lat, lon, x, y])
    for _ in range(200):
        x, y = rnd.uniform(-500, 16500), rnd.uniform(-500, 16500)
        lat, lon = t.arma_to_dcs(x, y)
        to_dcs.append([x, y, lat, lon])
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as fh:
        json.dump({"transform": t.to_json(), "dcs_to_arma": to_arma, "arma_to_dcs": to_dcs}, fh, indent=1)
        fh.write("\n")
    print(f"wrote {os.path.normpath(OUT)}")


if __name__ == "__main__":
    main()

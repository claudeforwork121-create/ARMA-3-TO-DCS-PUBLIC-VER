#!/usr/bin/env python3
"""DCS scenery (scenery.csv from the terrain dump) -> Terrain Builder object list.

Matching-map step 4 (docs/design/matching-map.md). Each DCS building, wall or bridge becomes
an Arma object of a similar size at the same spot and heading, so the pilot's pod and the
Arma players see the same town.

    python scenery_to_tb.py scenery.csv --map scenery_map.json --out objects.txt [--report unmapped.csv]

Rules, first match wins:
  1. scenery_map.json "types": an exact DCS type name -> Arma model
  2. scenery_map.json "contains": a word in the type name -> Arma model (e.g. "wall", "bridge")
  3. scenery_map.json "by_size": the smallest model whose footprint holds the DCS one
     (fallback, so every building gets *something* of the right size)
Anything left goes to the report.

Output: one line per object, Terrain Builder's text import layout
    "model";x;y;yaw;pitch;roll;scale;z;
with x shifted by TB's 200000 easting offset. VERIFY both the layout and the offset with one
object in Terrain Builder before importing thousands.
Python 3.8+, no extra packages.
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
from typing import Dict, List, Optional, Tuple

TB_EASTING_OFFSET = 200000.0


def load_map(path: str) -> dict:
    with open(path, encoding="utf-8") as fh:
        m = json.load(fh)
    m.setdefault("types", {})
    m.setdefault("contains", {})
    m.setdefault("by_size", [])
    for e in m["by_size"]:
        if not {"model", "len", "wid"} <= set(e):
            raise ValueError(f"by_size entry needs model, len, wid: {e}")
    # smallest first
    m["by_size"].sort(key=lambda e: e["len"] * e["wid"])
    return m


def pick(m: dict, dcs_type: str, length: float, width: float) -> Tuple[Optional[str], str]:
    """(Arma model or None, which rule matched)."""
    if dcs_type in m["types"]:
        return m["types"][dcs_type], "type"
    low = dcs_type.lower()
    for word, model in m["contains"].items():
        if word.lower() in low:
            return model, "contains"
    a, b = sorted((abs(length), abs(width)), reverse=True)
    if a > 0 and b > 0:
        for e in m["by_size"]:
            el, ew = sorted((e["len"], e["wid"]), reverse=True)
            if el >= a and ew >= b:
                return e["model"], "size"
    return None, "none"


def convert(rows: List[Dict[str, str]], m: dict) -> Tuple[List[str], List[Dict[str, str]], Dict[str, int]]:
    out, unmapped = [], []
    counts = {"type": 0, "contains": 0, "size": 0, "none": 0}
    for r in rows:
        try:
            x, y = float(r["arma_x"]), float(r["arma_y"])
            z = float(r.get("ground_h") or 0)
            hdg = float(r.get("heading_deg") or 0)
            ln, wd = float(r.get("len") or 0), float(r.get("wid") or 0)
        except (KeyError, ValueError):
            counts["none"] += 1
            unmapped.append(r)
            continue
        model, how = pick(m, r.get("type", ""), ln, wd)
        counts[how] += 1
        if not model:
            unmapped.append(r)
            continue
        # TB yaw: degrees clockwise from north, as DCS heading
        out.append(f'"{model}";{x + TB_EASTING_OFFSET:.3f};{y:.3f};{hdg % 360:.2f};0;0;1;{z:.3f};')
    return out, unmapped, counts


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("scenery")
    ap.add_argument("--map", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--report")
    a = ap.parse_args(argv)
    m = load_map(a.map)
    with open(a.scenery, newline="", encoding="utf-8") as fh:
        rows = list(csv.DictReader(r for r in fh if r.strip() and not r.startswith("#")))
    lines, unmapped, counts = convert(rows, m)
    with open(a.out, "w", encoding="utf-8", newline="\r\n") as fh:
        fh.write("\n".join(lines) + ("\n" if lines else ""))
    if a.report:
        with open(a.report, "w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=list(rows[0].keys()) if rows else ["type"])
            w.writeheader()
            w.writerows(unmapped)
    total = len(rows)
    print(f"{total} DCS objects: {counts['type']} by type name, {counts['contains']} by keyword, "
          f"{counts['size']} by size, {counts['none']} unmapped -> {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Calibrate the DCS <-> Arma coordinate transform from shared landmarks.

Python 3.8+, no extra packages. Run from anywhere; it only reads/writes the files you name.

Typical flow
------------
1. Pick the terrain box (once, before building the Arma terrain):
       python calibrate.py origin --lat 41.985 --lon 44.115 --size 16000 --out transform.json
   Prints the UTM SW corner to use when building the Arma terrain and writes a
   starting transform.json (identity: assumes Arma terrain == real-world UTM grid).

2. Make a landmarks sheet and fill it in:
       python calibrate.py template --out landmarks.csv
   For each landmark: lat/lon from DCS (F10 map or mission editor, decimal or DMS),
   x/y from Arma (debug console: copyToClipboard str getPosASL player while standing on it).
   Ground heights are optional but recommended (DCS: altitude shown in the editor/F10
   when the cursor is on the spot; Arma: the 3rd number of getPosASL).

3. Fit:
       python calibrate.py fit --landmarks landmarks.csv --transform transform.json
   Prints per-landmark errors, RMS, and a leave-one-out check, and updates transform.json.
   Target: RMS under 5 m.

4. Spot-check any point:
       python calibrate.py convert --transform transform.json --ll 41.9852 44.1124
       python calibrate.py convert --transform transform.json --arma 5210.5 7480.2
"""
from __future__ import annotations

import argparse
import csv
import datetime as _dt
import math
import os
import re
import statistics
import sys
from typing import List, Optional, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bridge_transform import (  # noqa: E402
    FITTERS, IDENTITY, Transform, apply_affine, box_origin, utm_zone_for,
)

PASS_RMS_M = 5.0

# ------------------------------------------------------------------ parsing
_DMS = re.compile(
    r"^\s*([NSEW])?\s*(-?\d+(?:\.\d+)?)\s*[°d:\s]\s*(\d+(?:\.\d+)?)?\s*['m:\s]?\s*(\d+(?:\.\d+)?)?\s*(?:\"|''|s)?\s*([NSEW])?\s*$",
    re.IGNORECASE,
)


def parse_angle(text: str) -> float:
    """Accept 41.9852, -44.1, N41°59'07.2", 41 59 07.2 N, 41:59:07.2, N 41°59.120' (DDM)."""
    s = text.strip().replace("’", "'").replace("”", '"').replace("″", '"').replace("′", "'")
    try:
        return float(s)
    except ValueError:
        pass
    m = _DMS.match(s)
    if not m:
        raise ValueError(f"can't read angle '{text}'")
    h1, deg, mins, secs, h2 = m.groups()
    val = abs(float(deg)) + float(mins or 0) / 60 + float(secs or 0) / 3600
    hemi = (h1 or h2 or "").upper()
    if hemi in ("S", "W") or deg.startswith("-"):
        val = -val
    return val


def _opt_float(row: dict, key: str) -> Optional[float]:
    v = (row.get(key) or "").strip()
    return float(v) if v else None


def read_landmarks(path: str) -> List[dict]:
    out = []
    with open(path, newline="", encoding="utf-8-sig") as fh:
        rows = [r for r in fh if r.strip() and not r.lstrip().startswith("#")]
    for i, row in enumerate(csv.DictReader(rows), start=2):
        try:
            if not (row.get("lat") or "").strip():
                continue
            out.append({
                "name": (row.get("name") or f"row{i}").strip(),
                "lat": parse_angle(row["lat"]),
                "lon": parse_angle(row["lon"]),
                "x": float(row["arma_x"]),
                "y": float(row["arma_y"]),
                "dcs_h": _opt_float(row, "dcs_ground_m"),
                "arma_h": _opt_float(row, "arma_ground_m"),
                "use": (row.get("use") or "y").strip().lower() not in ("n", "no", "0", "false"),
            })
        except (KeyError, ValueError) as exc:
            raise SystemExit(f"{path} line {i}: {exc}")
    return out


# ------------------------------------------------------------------ commands
def cmd_origin(a: argparse.Namespace) -> None:
    zone, oe, on = box_origin(a.lat, a.lon, a.size, a.snap)
    t = Transform(utm_zone=zone, origin_e=oe, origin_n=on, model="identity", affine=IDENTITY,
                  notes=f"box {a.size:.0f} m centred on {a.lat}, {a.lon}; not yet calibrated")
    print(f"UTM zone        : {zone}N")
    print(f"SW corner (E, N): {oe:.0f}, {on:.0f}")
    print(f"NE corner (E, N): {oe + a.size:.0f}, {on + a.size:.0f}")
    print(f"Box size        : {a.size:.0f} m")
    print("\nUse the SW corner as the real-world origin when you build the Arma terrain")
    print("(Terrain Builder / QGIS: crop SRTM + OSM to this box, UTM zone above).")
    if a.out:
        t.save(a.out)
        print(f"\nWrote {a.out} (identity transform until you run 'fit').")


TEMPLATE = """# Landmarks for calibrate.py. Lines starting with # are ignored.
# lat/lon: from DCS (decimal degrees or DMS like N41°59'07.2"). arma_x/arma_y: getPosASL in Arma.
# Heights optional (metres above sea level). use: y/n to include in the fit.
# Pick 10-20 sharp, unmistakable points spread over the WHOLE box:
#   bridge ends, road junctions, rail crossings, field corners, runway ends.
name,lat,lon,arma_x,arma_y,dcs_ground_m,arma_ground_m,use,notes
example_bridge_N_end,41.98520,44.11240,5210.5,7480.2,588,590,y,delete this row
"""


def cmd_template(a: argparse.Namespace) -> None:
    if os.path.exists(a.out) and not a.force:
        raise SystemExit(f"{a.out} exists; use --force to overwrite")
    with open(a.out, "w", encoding="utf-8") as fh:
        fh.write(TEMPLATE)
    print(f"Wrote {a.out}")


def _residuals(t_aff, pts) -> List[float]:
    return [math.hypot(*(lambda p: (p[0] - d[0], p[1] - d[1]))(apply_affine(t_aff, *s))) for s, d in pts]


def _rms(xs: List[float]) -> float:
    return math.sqrt(sum(x * x for x in xs) / len(xs)) if xs else float("nan")


def _loo(fitter, pts) -> Optional[float]:
    """Leave-one-out RMS: fit without each point, measure the error on that point."""
    errs = []
    for i in range(len(pts)):
        rest = pts[:i] + pts[i + 1:]
        try:
            m = fitter([p[0] for p in rest], [p[1] for p in rest])
        except ValueError:
            return None
        (s, d) = pts[i]
        x, y = apply_affine(m, *s)
        errs.append(math.hypot(x - d[0], y - d[1]))
    return _rms(errs)


def cmd_fit(a: argparse.Namespace) -> None:
    base = Transform.load(a.transform)
    marks = read_landmarks(a.landmarks)
    used = [m for m in marks if m["use"]]
    if not used:
        raise SystemExit("no landmarks with use=y")

    pts = [(base.ll_to_local(m["lat"], m["lon"]), (m["x"], m["y"])) for m in used]
    n = len(pts)

    model = a.model
    if model == "auto":
        model = "affine" if n >= 6 else "similarity" if n >= 2 else "translation"
    fitter, need = FITTERS[model]
    if n < need:
        raise SystemExit(f"{model} needs at least {need} landmarks, you have {n}")

    # Compare all models the data supports
    print(f"{n} landmarks used ({len(marks) - n} skipped)\n")
    print(f"{'model':<12}{'RMS m':>8}{'leave-one-out m':>18}")
    for name, (f, k) in FITTERS.items():
        if n >= k:
            try:
                m_ = f([p[0] for p in pts], [p[1] for p in pts])
                r = _rms(_residuals(m_, pts))
                loo = _loo(f, pts) if n > k else None
                star = "  <- chosen" if name == model else ""
                print(f"{name:<12}{r:>8.2f}{(f'{loo:.2f}' if loo is not None else '-'):>18}{star}")
            except ValueError as exc:
                print(f"{name:<12}  {exc}")

    aff = fitter([p[0] for p in pts], [p[1] for p in pts])
    res = _residuals(aff, pts)
    rms, mx = _rms(res), max(res)
    loo = _loo(fitter, pts) if n > need else None
    med = statistics.median(res)

    (a1, b1, c1), (d1, e1, f1) = aff
    scale = math.sqrt(abs(a1 * e1 - b1 * d1))
    rot = math.degrees(math.atan2(d1 - b1, a1 + e1))
    print(f"\nChosen: {model}.  scale {scale:.6f} ({(scale - 1) * 1e6:+.0f} ppm), rotation {rot:+.4f} deg, "
          f"shift ({c1:+.1f}, {f1:+.1f}) m")

    print(f"\n{'landmark':<28}{'err m':>8}{'dx':>8}{'dy':>8}{'height diff m':>16}")
    hdiffs = []
    for m, (s, d), r in zip(used, pts, res):
        x, y = apply_affine(aff, *s)
        hd = ""
        if m["dcs_h"] is not None and m["arma_h"] is not None:
            diff = m["arma_h"] - m["dcs_h"]
            hdiffs.append(diff)
            hd = f"{diff:+.1f}"
        flag = "  <- check" if (r > 3 * med and r > 2.0) or r > 15 else ""
        print(f"{m['name'][:27]:<28}{r:>8.2f}{x - d[0]:>8.1f}{y - d[1]:>8.1f}{hd:>16}{flag}")

    print(f"\nRMS {rms:.2f} m   max {mx:.2f} m   leave-one-out {('%.2f m' % loo) if loo is not None else 'n/a'}")
    verdict = "PASS" if rms < PASS_RMS_M else "NOT YET"
    print(f"Target RMS < {PASS_RMS_M:.0f} m: {verdict}")
    if loo is not None and loo > 2 * rms and loo > PASS_RMS_M:
        print("Leave-one-out is much worse than RMS: add more landmarks or try --model similarity.")
    if hdiffs:
        print(f"Ground height Arma-DCS: mean {statistics.mean(hdiffs):+.1f} m, "
              f"worst {max(hdiffs, key=abs):+.1f} m over {len(hdiffs)} landmarks")

    fit = {
        "n": n, "rms_m": round(rms, 3), "max_m": round(mx, 3),
        "loo_rms_m": round(loo, 3) if loo is not None else None,
        "scale_ppm": round((scale - 1) * 1e6, 1), "rotation_deg": round(rot, 5),
        "height_mean_diff_m": round(statistics.mean(hdiffs), 2) if hdiffs else None,
        "created": _dt.datetime.now().isoformat(timespec="seconds"),
        "landmarks_file": os.path.basename(a.landmarks),
    }
    out = Transform(utm_zone=base.utm_zone, origin_e=base.origin_e, origin_n=base.origin_n,
                    north=base.north, model=model, affine=aff, fit=fit, notes=base.notes)
    dest = a.out or a.transform
    out.save(dest)
    print(f"\nWrote {dest}")


def cmd_convert(a: argparse.Namespace) -> None:
    t = Transform.load(a.transform)
    if a.ll:
        lat, lon = parse_angle(a.ll[0]), parse_angle(a.ll[1])
        x, y = t.dcs_to_arma(lat, lon)
        print(f"DCS {lat:.6f}, {lon:.6f}  ->  Arma [{x:.2f}, {y:.2f}]")
    else:
        x, y = float(a.arma[0]), float(a.arma[1])
        lat, lon = t.arma_to_dcs(x, y)
        print(f"Arma [{x:.2f}, {y:.2f}]  ->  DCS {lat:.6f}, {lon:.6f}")


def main(argv=None) -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("origin", help="choose the terrain box and write a starting transform.json")
    p.add_argument("--lat", type=float, required=True, help="box centre latitude")
    p.add_argument("--lon", type=float, required=True, help="box centre longitude")
    p.add_argument("--size", type=float, default=16000, help="box side in metres (default 16000)")
    p.add_argument("--snap", type=float, default=100, help="round the corner to this many metres")
    p.add_argument("--out", help="write transform.json here")
    p.set_defaults(func=cmd_origin)

    p = sub.add_parser("template", help="write an empty landmarks.csv")
    p.add_argument("--out", default="landmarks.csv")
    p.add_argument("--force", action="store_true")
    p.set_defaults(func=cmd_template)

    p = sub.add_parser("fit", help="fit the transform to landmarks")
    p.add_argument("--landmarks", required=True)
    p.add_argument("--transform", required=True, help="transform.json from 'origin' (origin is kept)")
    p.add_argument("--model", default="auto", choices=["auto", "affine", "similarity", "translation"])
    p.add_argument("--out", help="write here instead of overwriting --transform")
    p.set_defaults(func=cmd_fit)

    p = sub.add_parser("convert", help="convert one point")
    p.add_argument("--transform", required=True)
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--ll", nargs=2, metavar=("LAT", "LON"))
    g.add_argument("--arma", nargs=2, metavar=("X", "Y"))
    p.set_defaults(func=cmd_convert)

    args = ap.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()

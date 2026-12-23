#!/usr/bin/env python3
"""Matching map, automated (docs/design/matching-map.md, "Automatic route").

No Terrain Builder. GameRealisticMap (github.com/jetelain/ArmaRealMap) builds a finished Arma 3
terrain mod from real-world data (OpenStreetMap roads/buildings/forests, NASA SRTM heights,
Sentinel-2 imagery) from a small config file, from the command line. Its terrain frame is
UTM with the south-west corner pinned, exactly the frame transform.json already uses, so the
coordinate transform is known before the map exists. This script:

  config   writes the GameRealisticMap config (.grma3m) for the bridge box, and the matching
           transform.json (identity, same south-west corner)
  build    runs GameRealisticMap's command line ("genmod") to make the mod. Windows, with
           Arma 3 Tools and Mikero's PboProject installed (GameRealisticMap's own requirement)
  align    measures how far DCS's world is shifted from the real world, by sliding the real
           roads (OpenStreetMap) over DCS's roads (the terrain dump's surface.asc) until they
           line up, and writes that shift into transform.json. No landmarks to collect by hand.

    python auto_map.py config --lat 41.985 --lon 44.115 --name gori_dcs --out map\\gori_dcs.grma3m --transform ..\\config\\transform.json
    python auto_map.py build  --config map\\gori_dcs.grma3m
    python auto_map.py align  --transform ..\\config\\transform.json --dump "%USERPROFILE%\\Saved Games\\DCS\\ArmaBridge\\terrain" --fetch

Python 3.8+, no extra packages. `align --fetch` downloads the roads from the Overpass API;
`--osm file.json` uses a saved Overpass answer instead.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import urllib.parse
import urllib.request
from typing import Dict, List, Optional, Sequence, Set, Tuple

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bridge_transform as bt  # noqa: E402

GRM_EXE_NAMES = ("GameRealisticMap.Arma3.CommandLine.exe", "GameRealisticMap.Arma3.CommandLine", "grma3")
OVERPASS = "https://overpass-api.de/api/interpreter"
ROAD_CODES = {4, 5}          # surface.asc: road, runway


# ------------------------------------------------------------------ config

def grm_config(t: bt.Transform, name: str, grid: int, cell: float, assets: str, target: Optional[str]) -> dict:
    """GameRealisticMap map config for the box whose SW corner is transform.json's origin."""
    lat, lon = bt.utm_to_ll(t.origin_e, t.origin_n, t.utm_zone, t.north)
    cfg = {
        "TileSize": None,
        "Resolution": 1,
        "PboPrefix": None,
        "FakeSatBlend": 0.5,
        "WorldName": name,
        "GridCellSize": cell,
        "GridSize": grid,
        "SouthWest": f"{lat:.9f}, {lon:.9f}",
        "Center": None,                       # SouthWest wins only when Center is empty
        "AssetConfigFile": assets,
        "TargetModDirectory": target,
    }
    return cfg


def check_grid(grid: int, cell: float) -> List[str]:
    probs = []
    if grid & (grid - 1) or not 256 <= grid <= 8192:
        probs.append(f"grid {grid} must be a power of two from 256 to 8192 (4096 is the safe largest for Arma 3)")
    if grid > 4096:
        probs.append("grids over 4096 are known to break in Arma 3: use 4096 and a bigger cell instead")
    if not 1 <= cell <= 50:
        probs.append(f"cell {cell} m is outside 1..50 m")
    return probs


def cmd_config(a: argparse.Namespace) -> int:
    size = a.grid * a.cell
    probs = check_grid(a.grid, a.cell)
    if a.lat is not None and a.lon is not None:
        zone, oe, on = bt.box_origin(a.lat, a.lon, size)
        t = bt.Transform(utm_zone=zone, origin_e=oe, origin_n=on, model="identity", affine=bt.IDENTITY,
                         notes=f"GameRealisticMap box {size:.0f} m centred on {a.lat}, {a.lon} (auto_map.py); run 'align' after a DCS terrain dump")
        if a.transform:
            t.save(a.transform)
            print(f"wrote {a.transform}")
    elif a.transform:
        t = bt.Transform.load(a.transform)
    else:
        print("give --lat/--lon (new box) or --transform (existing box)", file=sys.stderr)
        return 2
    sw_lat, sw_lon = bt.utm_to_ll(t.origin_e, t.origin_n, t.utm_zone, t.north)
    if bt.utm_zone_for(sw_lon) != t.utm_zone:
        probs.append(f"the SW corner is in UTM zone {bt.utm_zone_for(sw_lon)}, the box in {t.utm_zone}: "
                     "GameRealisticMap would use the corner's zone. Move the box so both agree")
    if not a.name.replace("_", "").isalnum() or not a.name[:1].isalpha():
        probs.append(f"world name '{a.name}' must be letters, digits and _ and start with a letter")
    for p in probs:
        print("PROBLEM:", p, file=sys.stderr)
    if probs:
        return 1
    cfg = grm_config(t, a.name, a.grid, a.cell, a.assets, a.target)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "w", encoding="utf-8") as fh:
        json.dump(cfg, fh, indent=2)
    print(f"wrote {a.out}: {a.grid} x {a.cell} m = {size:.0f} m box, SW corner {cfg['SouthWest']} (UTM {t.utm_zone}N "
          f"{t.origin_e:.0f} E {t.origin_n:.0f} N), assets {a.assets}")
    return 0


# ------------------------------------------------------------------ build

def find_grm(explicit: Optional[str]) -> Optional[str]:
    if explicit:
        return explicit if os.path.exists(explicit) else None
    if os.environ.get("GRMA3") and os.path.exists(os.environ["GRMA3"]):
        return os.environ["GRMA3"]
    for n in GRM_EXE_NAMES:
        p = shutil.which(n)
        if p:
            return p
    return None


def cmd_build(a: argparse.Namespace) -> int:
    exe = find_grm(a.grma3)
    if not exe:
        print("GameRealisticMap's command line wasn't found. Install GameRealisticMap Studio (Microsoft Store or the GitHub\n"
              "releases), open it once so it finds Arma 3 and writes modelinfo.json, then pass --grma3 <path to\n"
              "GameRealisticMap.Arma3.CommandLine.exe> or set GRMA3.", file=sys.stderr)
        return 2
    if os.name != "nt":
        print("note: 'genmod' only works on Windows with Arma 3 and Arma 3 Tools; on Linux use --wrp-only", file=sys.stderr)
    verb = "genwrp" if a.wrp_only else "genmod"
    cmd = [exe, verb, "--config", os.path.abspath(a.config)]
    print("running:", " ".join(cmd))
    return subprocess.call(cmd)


# ------------------------------------------------------------------ align

def read_asc(path: str) -> Tuple[dict, List[List[int]]]:
    """ESRI ASCII grid (the terrain dump's surface.asc): header and rows, north row first."""
    hdr: Dict[str, float] = {}
    rows: List[List[int]] = []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            parts = line.split()
            if not parts:
                continue
            if parts[0][0].isalpha():
                hdr[parts[0].lower()] = float(parts[1])
                continue
            rows.append([int(float(v)) for v in parts])
    return hdr, rows


def read_control(path: str) -> List[Tuple[float, float, float, float]]:
    """control.csv -> [(dump_x, dump_y, lat, lon)]"""
    import csv
    out = []
    with open(path, newline="", encoding="utf-8") as fh:
        for r in csv.DictReader(l for l in fh if l.strip() and not l.startswith("#")):
            out.append((float(r["arma_x"]), float(r["arma_y"]), float(r["lat"]), float(r["lon"])))
    return out


def dcs_roads_uv(t: bt.Transform, hdr: dict, rows: List[List[int]], control) -> List[Tuple[float, float]]:
    """Every DCS road / runway sample of the dump, in transform.json's UTM frame (u, v)."""
    src = [(x, y) for x, y, _, _ in control]
    dst = [t.ll_to_local(la, lo) for _, _, la, lo in control]
    aff = bt.fit_affine(src, dst)
    step = hdr["cellsize"]
    n = len(rows)
    pts = []
    for r, row in enumerate(rows):
        y = (n - 1 - r) * step                       # north row first
        for c, code in enumerate(row):
            if code in ROAD_CODES:
                pts.append(bt.apply_affine(aff, c * step, y))
    return pts


def osm_roads_uv(t: bt.Transform, osm: dict, spacing: float = 4.0) -> List[Tuple[float, float]]:
    """Points every `spacing` m along OSM highways (an Overpass JSON answer with geometry)."""
    pts = []
    for el in osm.get("elements", []):
        if el.get("type") != "way" or "highway" not in el.get("tags", {}):
            continue
        geom = el.get("geometry") or []
        uv = [t.ll_to_local(g["lat"], g["lon"]) for g in geom if "lat" in g and "lon" in g]
        for (u0, v0), (u1, v1) in zip(uv, uv[1:]):
            d = math.hypot(u1 - u0, v1 - v0)
            k = max(1, int(d / spacing))
            for i in range(k):
                f = i / k
                pts.append((u0 + (u1 - u0) * f, v0 + (v1 - v0) * f))
    return pts


def raster(pts: Sequence[Tuple[float, float]], res: float, dilate: int) -> Set[Tuple[int, int]]:
    s: Set[Tuple[int, int]] = set()
    for u, v in pts:
        i, j = int(math.floor(u / res)), int(math.floor(v / res))
        for di in range(-dilate, dilate + 1):
            for dj in range(-dilate, dilate + 1):
                s.add((i + di, j + dj))
    return s


def score(cells: Set[Tuple[int, int]], pts: Sequence[Tuple[float, float]], res: float, sx: float, sy: float) -> int:
    hits = 0
    for u, v in pts:
        if (int(math.floor((u + sx) / res)), int(math.floor((v + sy) / res))) in cells:
            hits += 1
    return hits


def best_shift(dcs: Sequence[Tuple[float, float]], osm: Sequence[Tuple[float, float]], max_m: float = 80.0) -> Tuple[float, float, int, int]:
    """The shift (sx, sy) that puts real roads on DCS's roads: DCS = real + shift.
    Coarse search (8 m steps, wide roads), then fine (1 m steps, narrow roads).
    Returns (sx, sy, hits at no shift, hits at the shift)."""
    coarse = raster(dcs, 4.0, 2)
    best = (0.0, 0.0, -1)
    r = int(max_m // 8)
    for i in range(-r, r + 1):
        for j in range(-r, r + 1):
            h = score(coarse, osm, 4.0, i * 8.0, j * 8.0)
            if h > best[2]:
                best = (i * 8.0, j * 8.0, h)
    fine = raster(dcs, 2.0, 1)
    cx, cy = best[0], best[1]
    best = (cx, cy, -1)
    for i in range(-10, 11):
        for j in range(-10, 11):
            h = score(fine, osm, 2.0, cx + i, cy + j)
            if h > best[2]:
                best = (cx + i, cy + j, h)
    return best[0], best[1], score(fine, osm, 2.0, 0.0, 0.0), best[2]


def overpass_query(t: bt.Transform, size: float) -> str:
    corners = [bt.utm_to_ll(t.origin_e + du, t.origin_n + dv, t.utm_zone, t.north) for du in (0, size) for dv in (0, size)]
    s, n = min(c[0] for c in corners), max(c[0] for c in corners)
    w, e = min(c[1] for c in corners), max(c[1] for c in corners)
    return f'[out:json][timeout:120];way["highway"]({s:.6f},{w:.6f},{n:.6f},{e:.6f});out geom;'


def cmd_align(a: argparse.Namespace) -> int:
    t = bt.Transform.load(a.transform)
    hdr, rows = read_asc(os.path.join(a.dump, "surface.asc"))
    control = read_control(os.path.join(a.dump, "control.csv"))
    size = (len(rows) - 1) * hdr["cellsize"]
    if a.osm:
        with open(a.osm, encoding="utf-8") as fh:
            osm = json.load(fh)
    elif a.fetch:
        q = overpass_query(t, size)
        req = urllib.request.Request(OVERPASS, data=urllib.parse.urlencode({"data": q}).encode(), headers={"User-Agent": "arma-dcs-bridge auto_map"})
        with urllib.request.urlopen(req, timeout=180) as r:
            osm = json.load(r)
        if a.save_osm:
            with open(a.save_osm, "w", encoding="utf-8") as fh:
                json.dump(osm, fh)
    else:
        print("give --osm <overpass.json> or --fetch", file=sys.stderr)
        return 2
    dcs = dcs_roads_uv(t, hdr, rows, control)
    real = osm_roads_uv(t, osm)
    if len(dcs) < 200 or len(real) < 200:
        print(f"too few road samples to align (DCS {len(dcs)}, OSM {len(real)}): pick a box with roads", file=sys.stderr)
        return 1
    sx, sy, h0, h1 = best_shift(dcs, real, a.max_shift)
    f0, f1 = h0 / len(real), h1 / len(real)
    print(f"real roads on DCS roads: {f0:.0%} as is, {f1:.0%} after shifting the real world {sx:+.0f} m east, {sy:+.0f} m north")
    if f1 < 0.25:
        print("too little overlap to trust (under 25%): DCS's roads differ too much from OpenStreetMap here. transform.json unchanged.")
        return 1
    if abs(sx) < 1.5 and abs(sy) < 1.5:
        print("DCS matches the real world here to within the 2 m grid: no shift needed.")
    # DCS position = real + shift, and the Arma map is the real world: Arma = DCS - shift
    a0, a1 = t.affine
    t.affine = ((a0[0], a0[1], a0[2] - (a0[0] * sx + a0[1] * sy)), (a1[0], a1[1], a1[2] - (a1[0] * sx + a1[1] * sy)))
    t._inv = bt.invert_affine(t.affine)
    t.model = "translation" if t.model in ("identity", "translation") else t.model
    t.fit = dict(t.fit, auto_map={"method": "OSM roads over DCS roads", "shift_m": [round(sx, 1), round(sy, 1)],
                                  "overlap_before": round(f0, 3), "overlap_after": round(f1, 3),
                                  "dcs_road_samples": len(dcs), "osm_road_samples": len(real)})
    if not a.dry_run:
        t.save(a.transform)
        print(f"wrote {a.transform}")
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("config", help="write the GameRealisticMap config and transform.json")
    c.add_argument("--lat", type=float)
    c.add_argument("--lon", type=float)
    c.add_argument("--transform", help="transform.json to read (existing box) or write (with --lat/--lon)")
    c.add_argument("--name", required=True, help="Arma world name, e.g. gori_dcs")
    c.add_argument("--grid", type=int, default=4096)
    c.add_argument("--cell", type=float, default=4.0)
    c.add_argument("--assets", default="builtin:CentralEurope.grma3a", help="builtin:CentralEurope.grma3a (Caucasus) or builtin:Sahel.grma3a (arid)")
    c.add_argument("--target", help="mod output folder (default: GameRealisticMap's)")
    c.add_argument("--out", required=True)
    b = sub.add_parser("build", help="run GameRealisticMap's command line")
    b.add_argument("--config", required=True)
    b.add_argument("--grma3")
    b.add_argument("--wrp-only", action="store_true")
    al = sub.add_parser("align", help="measure DCS's shift from the real world and put it in transform.json")
    al.add_argument("--transform", required=True)
    al.add_argument("--dump", required=True, help="the terrain dump folder (surface.asc, control.csv)")
    al.add_argument("--osm", help="a saved Overpass JSON answer")
    al.add_argument("--fetch", action="store_true", help="download the roads from the Overpass API")
    al.add_argument("--save-osm")
    al.add_argument("--max-shift", type=float, default=80.0)
    al.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    return {"config": cmd_config, "build": cmd_build, "align": cmd_align}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Generate the shared Gori ops graphics for the DCS-Arma bridge.

One source of truth for kill-box grid, contact points (CPs), initial points
(IPs) and target reference points (TRPs). Writes:

  config/ops_graphics.json          machine-readable, used by other tools
  docs/ops_graphics.csv             printable table
  arma/ops_graphics_markers.sqf     Arma map markers (run once on the server)
  dcs/ArmaBridge_OpsGraphics.lua    DCS F10 map marks (mission DO SCRIPT)
  docs/ops_graphics.png             kneeboard sketch (needs matplotlib)

Coordinates are computed from the terrain box (UTM 38N, SW corner
418600 E / 4640400 N, 16 km square). Arma x,y are box-local metres, which is
what the terrain uses before calibration. After calibration, re-run with
--transform config/transform.json so Arma positions include the fitted affine.

No dependencies beyond the standard library (matplotlib only for the PNG).
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import os
import sys
from typing import Dict, List, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bridge_transform as bt  # noqa: E402

ZONE = 38
ORIGIN_E, ORIGIN_N = 418600.0, 4640400.0
SIZE = 16000.0
COLS = "ABCD"            # west -> east
ROWS = "1234"            # south -> north
CELL = SIZE / 4          # 4 km kill-box cells
KEYPAD = CELL / 3        # GARS-style keypad, 1 = NW ... 9 = SE

# --------------------------------------------------------------------------- MGRS


_SET_COLS = ["ABCDEFGH", "JKLMNPQR", "STUVWXYZ"]
_ROW_LETTERS = "ABCDEFGHJKLMNPQRSTUV"
_LAT_BANDS = "CDEFGHJKLMNPQRSTUVWX"


def lat_band(lat: float) -> str:
    if lat >= 72:
        return "X"
    return _LAT_BANDS[int((lat + 80) // 8)]


def utm_to_mgrs(e: float, n: float, zone: int, lat: float, digits: int = 5) -> str:
    """UTM (northern hemisphere) to MGRS, standard (AA) lettering."""
    col_set = _SET_COLS[(zone - 1) % 3]
    col = col_set[int(e // 100000) - 1]
    row_offset = 5 if zone % 2 == 0 else 0
    row = _ROW_LETTERS[(int(n // 100000) + row_offset) % 20]
    scale = 10 ** (5 - digits)
    ee = int(e % 100000) // scale
    nn = int(n % 100000) // scale
    return f"{zone}{lat_band(lat)} {col}{row} {ee:0{digits}d} {nn:0{digits}d}"


# --------------------------------------------------------------------------- formats


def ddm(value: float, pos: str, neg: str, deg_width: int) -> str:
    """Degrees and decimal minutes, the A-10C CDU format: N41 58.123."""
    h = pos if value >= 0 else neg
    v = abs(value)
    d = int(v)
    m = (v - d) * 60
    if round(m, 3) >= 60:
        d, m = d + 1, 0.0
    return f"{h}{d:0{deg_width}d} {m:06.3f}"


def dms(value: float, pos: str, neg: str) -> str:
    h = pos if value >= 0 else neg
    v = abs(value)
    d = int(v)
    m = int((v - d) * 60)
    s = (v - d - m / 60) * 3600
    return f"{h}{d}°{m:02d}'{s:04.1f}\""


# --------------------------------------------------------------------------- graphics


def local(x: float, y: float) -> Tuple[float, float]:
    """Box-local metres -> UTM."""
    return ORIGIN_E + x, ORIGIN_N + y


def polar(bearing_deg: float, dist_m: float) -> Tuple[float, float]:
    """Point at a true bearing and distance from the box centre (box-local)."""
    c = SIZE / 2
    r = math.radians(bearing_deg)
    return c + dist_m * math.sin(r), c + dist_m * math.cos(r)


CP_NAMES = {0: "MAPLE", 90: "BIRCH", 180: "CEDAR", 270: "ASPEN"}
IP_NAMES = {0: "ANVIL", 45: "BOLT", 90: "CHISEL", 135: "DRILL",
            180: "FORGE", 225: "GAUGE", 270: "LATHE", 315: "RIVET"}
CP_DIST = 20000.0
IP_DIST = 13000.0


def build_points() -> List[Dict]:
    pts: List[Dict] = []
    for brg, name in CP_NAMES.items():
        x, y = polar(brg, CP_DIST)
        pts.append(dict(name=name, kind="CP", note=f"Contact point / holding, {CP_DIST/1000:.0f} km {brg:03d}° T from box centre. DCS only (outside the Arma terrain)", x=x, y=y))
    for brg, name in IP_NAMES.items():
        x, y = polar(brg, IP_DIST)
        pts.append(dict(name=name, kind="IP", note=f"Initial point, {IP_DIST/1000:.0f} km {brg:03d}° T from box centre. DCS only", x=x, y=y))
    n = 1
    for j in (3, 2, 1):           # north row first so TRP 01 is NW like a keypad
        for i in (1, 2, 3):
            x, y = i * CELL, j * CELL
            pts.append(dict(name=f"TRP {n:02d}", kind="TRP", note=("Kill-box corner; also the default ECHO point for keyhole holding. " if n == 5 else "Kill-box corner. ") + "Survey in game and add a terrain description", x=x, y=y))
            n += 1
    return pts


def build_cells() -> List[Dict]:
    cells = []
    for ci, c in enumerate(COLS):
        for ri, r in enumerate(ROWS):
            x0, y0 = ci * CELL, ri * CELL
            cells.append(dict(name=f"{c}{r}", x0=x0, y0=y0, x1=x0 + CELL, y1=y0 + CELL))
    return cells


def keypad_of(x: float, y: float) -> str:
    """Kill-box reference for a box-local point, e.g. 'C3-7'."""
    if not (0 <= x < SIZE and 0 <= y < SIZE):
        return "outside"
    ci, ri = int(x // CELL), int(y // CELL)
    kx = int((x - ci * CELL) // KEYPAD)          # 0..2 west->east
    ky = int((y - ri * CELL) // KEYPAD)          # 0..2 south->north
    key = (2 - ky) * 3 + kx + 1                  # 1 = NW, 9 = SE
    return f"{COLS[ci]}{ROWS[ri]}-{key}"


def enrich(p: Dict, tf: "bt.Transform | None") -> Dict:
    e, n = local(p["x"], p["y"])
    lat, lon = bt.utm_to_ll(e, n, ZONE)
    out = dict(p)
    out.update(
        utm_e=round(e, 1), utm_n=round(n, 1),
        lat=round(lat, 6), lon=round(lon, 6),
        ddm=f"{ddm(lat, 'N', 'S', 2)} {ddm(lon, 'E', 'W', 3)}",
        dms=f"{dms(lat, 'N', 'S')} {dms(lon, 'E', 'W')}",
        mgrs=utm_to_mgrs(e, n, ZONE, lat),
        keypad=keypad_of(p["x"], p["y"]),
        in_arma=0 <= p["x"] <= SIZE and 0 <= p["y"] <= SIZE,
    )
    if tf is not None:
        ax, ay = tf.dcs_to_arma(lat, lon)
    else:
        ax, ay = p["x"], p["y"]
    out["arma_x"], out["arma_y"] = round(ax, 1), round(ay, 1)
    return out


# --------------------------------------------------------------------------- writers


def write_json(path: str, pts: List[Dict], cells: List[Dict]) -> None:
    doc = dict(
        version=1, zone=ZONE, origin_utm=[ORIGIN_E, ORIGIN_N], size_m=SIZE,
        killbox=dict(columns=COLS, rows=ROWS, cell_m=CELL, keypad="1=NW ... 9=SE", cells=cells),
        points=pts,
    )
    with open(path, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2, ensure_ascii=False)


def write_csv(path: str, pts: List[Dict]) -> None:
    cols = ["name", "kind", "mgrs", "ddm", "lat", "lon", "keypad", "arma_x", "arma_y", "in_arma", "note"]
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=cols, extrasaction="ignore")
        w.writeheader()
        for p in pts:
            w.writerow(p)


def write_sqf(path: str, pts: List[Dict], cells: List[Dict]) -> None:
    lines = [
        "// Generated by tools/ops_graphics.py. Run once on the server (initServer.sqf):",
        '//   [] execVM "ops_graphics_markers.sqf";',
        "// Kill-box cells as outlined rectangles, TRPs as markers. CPs/IPs are outside",
        "// the Arma terrain and are written to the RPT log only.",
        "if (!isServer) exitWith {};",
        'private ["_m", "_l", "_p"];',
    ]
    for c in cells:
        cx, cy = (c["x0"] + c["x1"]) / 2, (c["y0"] + c["y1"]) / 2
        lines += [
            f'_m = createMarker ["og_kb_{c["name"]}", [{cx:.1f}, {cy:.1f}]];',
            # every change but the last is local: the last global one sends the whole marker once
            '_m setMarkerShapeLocal "RECTANGLE"; _m setMarkerBrushLocal "Border"; _m setMarkerColorLocal "ColorBlack";',
            f"_m setMarkerSize [{CELL/2:.1f}, {CELL/2:.1f}];",
            f'_l = createMarker ["og_kbl_{c["name"]}", [{c["x0"] + 400:.1f}, {c["y1"] - 400:.1f}]];',
            f'_l setMarkerTypeLocal "mil_dot"; _l setMarkerColorLocal "ColorBlack"; _l setMarkerAlphaLocal 0.8; _l setMarkerText "{c["name"]}";',
        ]
    for p in pts:
        if not p["in_arma"]:
            continue
        mid = "og_" + p["name"].replace(" ", "_").lower()
        typ = "mil_triangle" if p["kind"] == "TRP" else "mil_circle"
        lines += [
            f'_p = createMarker ["{mid}", [{p["arma_x"]:.1f}, {p["arma_y"]:.1f}]];',
            f'_p setMarkerTypeLocal "{typ}"; _p setMarkerColorLocal "ColorBLUFOR"; _p setMarkerText "{p["name"]}";',
        ]
    outside = ", ".join(p["name"] for p in pts if not p["in_arma"])
    lines.append(f'diag_log "[ops_graphics] markers created. DCS-only points: {outside}";')
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def write_lua(path: str, pts: List[Dict]) -> None:
    lines = [
        "-- Generated by tools/ops_graphics.py. Paste into a DO SCRIPT (or DO SCRIPT FILE)",
        "-- trigger at mission start. Adds F10 map marks for every ops-graphics point.",
        "local pts = {",
    ]
    for p in pts:
        label = f'{p["name"]} ({p["kind"]}) {p["mgrs"]}'
        lines.append(f'  {{ "{label}", {p["lat"]:.6f}, {p["lon"]:.6f} }},')
    lines += [
        "}",
        "for i, p in ipairs(pts) do",
        "  local v3 = coord.LLtoLO(p[2], p[3], 0)",
        "  trigger.action.markToAll(9000 + i, p[1], v3, true)",
        "end",
        'env.info("[ArmaBridge] ops graphics: " .. #pts .. " marks")',
    ]
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def write_png(path: str, pts: List[Dict], cells: List[Dict]) -> bool:
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        return False
    fig, ax = plt.subplots(figsize=(8.5, 8.5), dpi=150)
    km = 1000.0
    for c in cells:
        ax.add_patch(plt.Rectangle((c["x0"] / km, c["y0"] / km), CELL / km, CELL / km,
                                   fill=False, lw=1.2, color="black"))
        ax.text(c["x0"] / km + 0.2, c["y1"] / km - 0.6, c["name"], fontsize=11, weight="bold")
        for k in range(1, 3):
            ax.plot([c["x0"] / km + k * KEYPAD / km] * 2, [c["y0"] / km, c["y1"] / km], lw=0.3, color="grey")
            ax.plot([c["x0"] / km, c["x1"] / km], [c["y0"] / km + k * KEYPAD / km] * 2, lw=0.3, color="grey")
    style = {"CP": ("s", "tab:red"), "IP": ("^", "tab:orange"), "TRP": ("o", "tab:blue")}
    for p in pts:
        m, col = style[p["kind"]]
        ax.plot(p["x"] / km, p["y"] / km, m, color=col, ms=8)
        ax.annotate(p["name"], (p["x"] / km, p["y"] / km), xytext=(5, 5), textcoords="offset points", fontsize=8)
    ax.set_aspect("equal")
    ax.set_xlim(-14, 30); ax.set_ylim(-14, 30)
    ax.add_patch(plt.Rectangle((0, 0), SIZE / km, SIZE / km, fill=False, lw=2.5, color="tab:green"))
    ax.text(0.2, -1.2, "Arma terrain edge", color="tab:green", fontsize=8)
    ax.set_xlabel("km east of box SW corner"); ax.set_ylabel("km north of box SW corner")
    ax.set_title("Gori ops graphics (no terrain). Kill box A1-D4, keypad 1=NW..9=SE\n"
                 "Red = CP (holding), orange = IP, blue = TRP (TRP 05 = ECHO). Grid north up")
    ax.grid(False)
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)
    return True


def main(argv: List[str] | None = None) -> int:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--transform", help="transform.json after calibration (default: box-local identity)")
    ap.add_argument("--out", default=root, help="repo root to write into")
    a = ap.parse_args(argv)
    tf = bt.Transform.load(a.transform) if a.transform else None
    pts = [enrich(p, tf) for p in build_points()]
    cells = build_cells()
    for d in ("config", "docs", "arma", "dcs"):
        os.makedirs(os.path.join(a.out, d), exist_ok=True)
    write_json(os.path.join(a.out, "config", "ops_graphics.json"), pts, cells)
    write_csv(os.path.join(a.out, "docs", "ops_graphics.csv"), pts)
    write_sqf(os.path.join(a.out, "arma", "ops_graphics_markers.sqf"), pts, cells)
    write_lua(os.path.join(a.out, "dcs", "ArmaBridge_OpsGraphics.lua"), pts)
    png = write_png(os.path.join(a.out, "docs", "ops_graphics.png"), pts, cells)
    print(f"{len(pts)} points, {len(cells)} kill-box cells written{' + PNG' if png else ''}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

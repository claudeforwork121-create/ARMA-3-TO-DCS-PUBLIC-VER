#!/usr/bin/env python3
"""Self-running scenario generator for the solo-JTAC training ladder.

Usage
    python3 scenario_gen.py --mode cas_laser --difficulty 1 --seed 4417
    python3 scenario_gen.py --mode mission --difficulty 3            # random seed
    python3 scenario_gen.py --list                                   # modes

Writes missions/out/<mode>_d<difficulty>_<seed>/:
    scenario_data.sqf   data for arma/scenario/scenario_run.sqf (server)
    card_jtac.md        what the JTAC is told (approximate intel only)
    card_pilot.md       what the pilot is told, incl. DCS settings to enter
    answer_key.json     everything, incl. hidden threats and the inject plan.
                        Read by tools/score.py. Don't open it before the event.

Python picks *areas* (keypad-sized), counts, roles, timing and the date and
weather. Arma picks exact positions at run time (roads, buildings, open ground)
and logs them, so the JTAC has to find the targets the way a real one would.

Standard library only. Same seed + mode + difficulty = same scenario.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import math
import os
import random
import sys
from typing import Dict, List, Optional, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bridge_transform as bt  # noqa: E402
import ops_graphics as og      # noqa: E402

SIZE = og.SIZE
MARGIN = 1500.0          # keep targets this far inside the terrain edge
NM = 1852.0

# Ranges (m) used to judge whether a run-in passes through a known threat.
# Rough planning values for the AI systems the generator places (OPFOR Volume).
THREAT_RANGE = {"manpads": 4500, "aaa": 4000, "shorad": 10000, "sam": 30000}

# --------------------------------------------------------------------------- modes

# kind of target -> what Arma builds (see scenario_run.sqf)
#   vehicles  : n vehicles of roles, in the open or in a treeline
#   bunker    : sandbag bunker + HMG + infantry
#   infantry  : infantry group defending an area
#   convoy    : column of vehicles driving along a road
#   garrison  : infantry inside a building (urban); civilians may be added
#   assault   : infantry + IFV that move onto the JTAC (troops in contact)
MODES: Dict[str, Dict] = {
    "cas_dry":     dict(level="J1", desc="Dry 9-line, single truck", targets=[("vehicles", ["truck"], 1, "open")], dist=(2800, 3200), injects=[], ad="none"),
    "cas_area":    dict(level="J2", desc="Type 3 on a vehicle group", targets=[("vehicles", ["truck", "apc", "apc", "truck"], 4, "open")], dist=(1500, 2500), injects=[], ad="none"),
    "cas_coord":   dict(level="J3", desc="Bomb on coordinate, bunker", targets=[("bunker", ["rifleman", "rifleman", "mg"], 3, "open")], dist=(700, 900), injects=[], ad="none"),
    "cas_laser":   dict(level="J4", desc="LGB with ground designator, tank in treeline", targets=[("vehicles", ["tank"], 1, "forest")], dist=(1800, 2200), injects=["laser_fail"], ad="none"),
    "cas_mixed":   dict(level="T2", desc="Tier 2 check ride: coordinate + laser", targets=[("bunker", ["rifleman", "mg"], 2, "open"), ("vehicles", ["tank", "apc"], 2, "forest")], dist=(1500, 2500), injects=[], ad="none"),
    "cas_contact": dict(level="J5", desc="Control while being hunted", targets=[("vehicles", ["apc", "truck", "apc"], 3, "open")], dist=(1800, 2200), injects=["contact"], ad="none"),
    "cas_convoy":  dict(level="J6", desc="Moving convoy, re-attacks", targets=[("convoy", ["truck", "apc", "truck"], 3, "road")], dist=(1300, 1700), injects=[], ad="none"),
    "cas_threat":  dict(level="J7", desc="Defended target", targets=[("vehicles", ["tank", "tank", "apc"], 3, "open"), ("bunker", ["rifleman", "mg"], 2, "open")], dist=(2500, 3500), injects=[], ad="threat"),
    "cas_urban":   dict(level="J8", desc="Urban CAS with civilians", targets=[("garrison", ["rifleman", "rifleman", "mg", "at"], 4, "town")], dist=(1200, 1800), injects=[], ad="none", civilians=8),
    "cas_night":   dict(level="J9", desc="Night CAS, IR + coordinate", targets=[("infantry", ["rifleman", "rifleman", "mg", "at", "rifleman"], 5, "town")], dist=(600, 1000), injects=["ir_decoy"], ad="none", night=True),
    "cas_tic":     dict(level="J10", desc="Danger close on yourself", targets=[("assault", ["rifleman", "rifleman", "mg", "at", "rifleman", "ifv"], 6, "open")], dist=(250, 350), injects=[], ad="manpads"),
    "mission":     dict(level="T4/J11", desc="Full random mission", targets=None, dist=(1500, 3500), injects=None, ad="scale"),
    "range":       dict(level="G1-G10", desc="Ground drills against AI patrols, no aircraft", targets=[("infantry", ["rifleman", "rifleman", "mg", "rifleman"], 4, "open")], dist=(800, 1200), injects=[], ad="none", no_air=True),
    "killhouse":   dict(level="CQB", desc="Building clearing, no civilians", targets=[("garrison", ["rifleman", "rifleman", "rifleman", "mg"], 4, "town")], dist=(200, 400), injects=[], ad="none", no_air=True),
    "urban_clear": dict(level="T3", desc="Building clearing with civilians", targets=[("garrison", ["rifleman", "rifleman", "mg", "rifleman"], 4, "town")], dist=(200, 400), injects=[], ad="none", no_air=True, civilians=4, civ_inside=True),
}

INJECTS = ["contact", "laser_fail", "radio_fail", "wounded", "target_moves",
           "friendly_near", "civilians", "weather", "ir_decoy", "jet_hit", "rtb"]
PILOT_INJECTS = {"rtb", "jet_hit"}

LOADOUT = {
    "cas_dry": "Anything; no weapons will be released",
    "cas_area": "GAU-8 (CM), 2 × LAU-131 rockets (M151)",
    "cas_coord": "2 × GBU-38 (JDAM), GAU-8",
    "cas_laser": "2 × GBU-12, GAU-8",
    "cas_mixed": "2 × GBU-38, 2 × GBU-12, GAU-8",
    "cas_contact": "2 × GBU-12, 2 × AGM-65D, GAU-8",
    "cas_convoy": "4 × AGM-65D/H, GAU-8",
    "cas_threat": "2 × AGM-65D, 2 × GBU-38, GAU-8, full countermeasures",
    "cas_urban": "2 × GBU-12, GAU-8 (Urban Mix if available)",
    "cas_night": "2 × GBU-12, 2 × GBU-38, GAU-8, LITENING",
    "cas_tic": "APKWS (LAU-131 with APKWS), GAU-8, 2 × AGM-65D",
    "mission": "Mixed: 2 × GBU-12, 2 × GBU-38, 2 × AGM-65D, 1 × LAU-131 APKWS, GAU-8",
}

# --------------------------------------------------------------------------- helpers


def bearing(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    return (math.degrees(math.atan2(b[0] - a[0], b[1] - a[1])) + 360) % 360


def dist(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    return math.hypot(b[0] - a[0], b[1] - a[1])


def ang_diff(a: float, b: float) -> float:
    return abs((a - b + 180) % 360 - 180)


def seg_point_dist(p: Tuple[float, float], a: Tuple[float, float], b: Tuple[float, float]) -> float:
    ax, ay = a; bx, by = b; px, py = p
    dx, dy = bx - ax, by - ay
    L = dx * dx + dy * dy
    t = 0.0 if L == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / L))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def inside(p: Tuple[float, float], margin: float) -> bool:
    return margin <= p[0] <= SIZE - margin and margin <= p[1] <= SIZE - margin


def mgrs_of(p: Tuple[float, float], digits: int = 4) -> str:
    e, n = og.local(*p)
    lat, _ = bt.utm_to_ll(e, n, og.ZONE)
    return og.utm_to_mgrs(e, n, og.ZONE, lat, digits)


def laser_code(rng: random.Random) -> int:
    # Valid PRF codes 1511-1788: first digit 1, second 5-7, last two 1-8.
    return int(f"1{rng.randint(5, 7)}{rng.randint(1, 8)}{rng.randint(1, 8)}")


def moon_illumination(when: dt.datetime) -> float:
    """Approximate fraction of the moon lit (0..1). Good to a few percent."""
    ref_new = dt.datetime(2000, 1, 6, 18, 14)
    synodic = 29.530588853
    age = ((when - ref_new).total_seconds() / 86400.0) % synodic
    return (1 - math.cos(2 * math.pi * age / synodic)) / 2


# --------------------------------------------------------------------------- build


def difficulty_params(d: int) -> Dict:
    return dict(
        ai_skill=round(0.25 + 0.1 * d, 2),
        hidden_frac=0.0 if d <= 1 else (0.25 if d <= 3 else 0.5),
        patrols=max(0, d - 1),
        n_injects=[0, 0, 1, 2, 3, 4][d],
        time_limit=[30, 30, 45, 60, 75, 90][d],
        ad_tiers=[[], [], ["manpads"], ["manpads", "aaa"], ["manpads", "aaa", "shorad"], ["manpads", "aaa", "shorad", "sam"]][d],
    )


def pick_area(rng: random.Random, avoid: List[Tuple[float, float]], min_sep: float = 2000) -> Tuple[float, float]:
    for _ in range(500):
        p = (rng.uniform(MARGIN, SIZE - MARGIN), rng.uniform(MARGIN, SIZE - MARGIN))
        if all(dist(p, q) >= min_sep for q in avoid):
            return p
    return (SIZE / 2, SIZE / 2)


def place_jtac(rng: random.Random, tgt: Tuple[float, float], d_range: Tuple[float, float]) -> Tuple[float, float]:
    for _ in range(500):
        b = rng.uniform(0, 360)
        r = rng.uniform(*d_range)
        p = (tgt[0] + r * math.sin(math.radians(b)), tgt[1] + r * math.cos(math.radians(b)))
        if inside(p, 300):
            return p
    return (SIZE / 2, SIZE / 2)


def build_ad(rng: random.Random, tiers: List[str], centre: Tuple[float, float], hidden_frac: float) -> List[Dict]:
    ring = {"manpads": (300, 800), "aaa": (500, 1000), "shorad": (1500, 3000), "sam": (4000, 6000)}
    roles = {"manpads": ["aa_soldier", "aa_soldier", "rifleman"], "aaa": ["aaa"], "shorad": ["shorad"], "sam": ["sam", "radar"]}
    out = []
    for i, t in enumerate(tiers):
        r = rng.uniform(*ring[t]); b = rng.uniform(0, 360)
        p = (centre[0] + r * math.sin(math.radians(b)), centre[1] + r * math.cos(math.radians(b)))
        p = (min(max(p[0], 200), SIZE - 200), min(max(p[1], 200), SIZE - 200))
        out.append(dict(id=f"AD{i+1}", tier=t, roles=roles[t], x=round(p[0], 1), y=round(p[1], 1),
                        r=200, known=rng.random() >= hidden_frac))
    return out


def suggest_ips(tgt: Tuple[float, float], jtac: Tuple[float, float], ad: List[Dict], laser: bool) -> List[Dict]:
    ips = [p for p in og.build_points() if p["kind"] == "IP"]
    ltl = bearing(jtac, tgt)
    out = []
    for ip in ips:
        a = (ip["x"], ip["y"])
        hdg = bearing(a, tgt)
        rng_nm = dist(a, tgt) / NM
        score = 0.0
        threats = [t["id"] for t in ad if t["known"] and seg_point_dist((t["x"], t["y"]), a, tgt) < THREAT_RANGE[t["tier"]] and t["tier"] != "sam"]
        score += 10 * len(threats)
        off = ang_diff(hdg, ltl)
        laser_ok = 10 < off < 45
        if laser and not laser_ok:
            score += 20
        if seg_point_dist(jtac, a, tgt) < 600 and dist(jtac, tgt) > 600:
            score += 5          # run-in passes over the JTAC
        out.append(dict(ip=ip["name"], heading_true=round(hdg), dist_nm=round(rng_nm, 1),
                        ltl_offset=round(off), laser_ok=laser_ok, threats=threats, score=score))
    out.sort(key=lambda d: (d["score"], d["dist_nm"]))
    return out[:3]


def build(mode: str, difficulty: int, seed: int, injects_on: Optional[bool] = None) -> Dict:
    if mode not in MODES:
        raise ValueError(f"unknown mode {mode}")
    if not 0 <= difficulty <= 5:
        raise ValueError("difficulty must be 0..5")
    rng = random.Random(f"{mode}:{difficulty}:{seed}")
    m = MODES[mode]
    P = difficulty_params(difficulty)

    # Target list
    spec = m["targets"]
    if spec is None:   # full mission: 2-3 random target sets
        pool = [("vehicles", ["tank", "apc"], 2, "forest"), ("bunker", ["rifleman", "mg"], 2, "open"),
                ("convoy", ["truck", "apc", "truck"], 3, "road"), ("garrison", ["rifleman", "mg", "at"], 3, "town"),
                ("vehicles", ["apc", "truck", "truck"], 3, "open"), ("infantry", ["rifleman", "rifleman", "mg", "at"], 4, "open")]
        spec = rng.sample(pool, 2 + (difficulty >= 3))
    centres: List[Tuple[float, float]] = []
    targets = []
    for i, (kind, roles, n, terrain) in enumerate(spec):
        c = pick_area(rng, centres, 2500 if mode == "mission" else 1200)
        centres.append(c)
        targets.append(dict(id=f"T{i+1}", kind=kind, roles=roles[:n], terrain=terrain,
                            x=round(c[0], 1), y=round(c[1], 1), r=400 if kind != "convoy" else 800,
                            keypad=og.keypad_of(*c), priority=i + 1))

    # JTAC start relative to the first target
    t0 = (targets[0]["x"], targets[0]["y"])
    jtac = place_jtac(rng, t0, m["dist"])

    # Air defence
    if m["ad"] == "threat":
        tiers = ["manpads", "aaa", "shorad"]
    elif m["ad"] == "manpads":
        tiers = ["manpads"]
    elif m["ad"] == "scale":
        tiers = P["ad_tiers"]
    else:
        tiers = []
    ad = build_ad(rng, tiers, t0, P["hidden_frac"])

    # Patrols around targets (not in dry/range-type basics)
    patrols = []
    if mode in ("mission", "cas_threat", "cas_urban", "range", "cas_night"):
        for i in range(max(P["patrols"], 1 if mode == "range" else 0)):
            c = (targets[i % len(targets)]["x"], targets[i % len(targets)]["y"])
            patrols.append(dict(id=f"P{i+1}", roles=["rifleman", "rifleman", "mg", "rifleman"], x=c[0], y=c[1], r=600))

    # Injects
    no_air = m.get("no_air", False)
    if m["injects"] is None or injects_on:
        allowed = [x for x in INJECTS if not (no_air and x in ("laser_fail", "radio_fail", "ir_decoy", "jet_hit", "rtb", "friendly_near"))]
        n_inj = P["n_injects"] if m["injects"] is None else max(1, P["n_injects"])
        chosen = list(m["injects"] or []) + rng.sample(allowed, min(n_inj, len(allowed)))
    else:
        chosen = list(m["injects"])
    seen = set()
    inject_plan = []
    for x in chosen:
        if x in seen:
            continue
        seen.add(x)
        t = rng.uniform(6, max(8, P["time_limit"] * 0.7))
        inject_plan.append(dict(type=x, t_min=round(t, 1), target=rng.choice(targets)["id"]))
    inject_plan.sort(key=lambda d: d["t_min"])

    # Date, time, weather
    night = m.get("night", False) or (mode == "mission" and difficulty >= 4 and rng.random() < 0.4)
    day = dt.date(2026, 1, 1) + dt.timedelta(days=rng.randrange(365))
    for _ in range(40):
        hour = rng.choice([21, 22, 23, 0, 1, 2]) if night else rng.randint(8, 15)
        when = dt.datetime(day.year, day.month, day.day, hour, rng.choice([0, 15, 30, 45]))
        illum = moon_illumination(when)
        if not night or difficulty < 3 or illum < 0.3:
            break
        day += dt.timedelta(days=3)
    overcast = round(rng.uniform(0, 0.3 + 0.08 * difficulty), 2)
    fog = round(rng.uniform(0, 0.05 * difficulty), 2)
    wind_dir = rng.randrange(0, 360, 10)
    wind_kt = rng.randint(0, 6 + 3 * difficulty)
    vis_km = 10 if fog < 0.1 else (6 if fog < 0.2 else 3)

    laser = mode in ("cas_laser", "cas_mixed", "cas_night", "mission", "cas_urban", "cas_threat")
    for t in targets:
        t["ips"] = suggest_ips((t["x"], t["y"]), jtac, ad, laser)

    code = laser_code(rng)
    letters = "ABCDEFGHJKLMNPQRSTUVWXYZ"
    auth = {rng.choice(letters) + rng.choice(letters): rng.choice(letters) + rng.choice(letters) for _ in range(4)}

    return dict(
        version=1, mode=mode, level=m["level"], description=m["desc"], difficulty=difficulty, seed=seed,
        callsigns=dict(jtac="SABER 11", aircraft="HAWG 11"),
        ai_skill=P["ai_skill"], time_limit_min=P["time_limit"], no_air=no_air,
        date=[when.year, when.month, when.day, when.hour, when.minute], night=night,
        moon_illum=round(illum, 2),
        weather=dict(overcast=overcast, fog=fog, wind_dir=wind_dir, wind_kt=wind_kt, vis_km=vis_km),
        jtac=dict(x=round(jtac[0], 1), y=round(jtac[1], 1), mgrs=mgrs_of(jtac)),
        targets=targets, ad=ad, patrols=patrols,
        civilians=dict(count=m.get("civilians", 0), inside=m.get("civ_inside", False), near="T1"),
        injects=inject_plan, laser_code=code, auth=auth,
        loadout=LOADOUT.get(mode, LOADOUT["mission"]),
        holding=rng.choice(["MAPLE", "BIRCH", "CEDAR", "ASPEN"]),
    )


# --------------------------------------------------------------------------- writers


def to_sqf(v) -> str:
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return '"' + v.replace('"', '""') + '"'
    if isinstance(v, (list, tuple)):
        return "[" + ", ".join(to_sqf(x) for x in v) + "]"
    if isinstance(v, dict):
        return "createHashMapFromArray [" + ", ".join(f"[{to_sqf(str(k))}, {to_sqf(x)}]" for k, x in v.items()) + "]"
    if v is None:
        return "nil"
    raise TypeError(type(v))


def write_sqf(path: str, S: Dict) -> None:
    keep = {k: S[k] for k in ("mode", "difficulty", "seed", "ai_skill", "time_limit_min", "date", "night",
                              "weather", "jtac", "targets", "ad", "patrols", "civilians", "injects",
                              "laser_code", "no_air", "callsigns")}
    with open(path, "w", encoding="utf-8") as f:
        f.write("// Generated by tools/scenario_gen.py. Do not edit; regenerate instead.\n")
        f.write(f"// {S['mode']} difficulty {S['difficulty']} seed {S['seed']}\n")
        f.write(to_sqf(keep) + "\n")


def _threat_lines(S: Dict, known_only: bool) -> List[str]:
    names = {"manpads": "MANPADS team", "aaa": "AAA / gun-missile AA vehicle", "shorad": "Short-range SAM", "sam": "Medium-range SAM with radar"}
    out = []
    for a in S["ad"]:
        if known_only and not a["known"]:
            continue
        out.append(f"- **{a['id']}** {names[a['tier']]}, reported near **{og.keypad_of(a['x'], a['y'])}** (planning range {THREAT_RANGE[a['tier']]/1000:.1f} km)")
    if not out:
        out.append("- None reported" + (". That doesn't mean none exist." if S["difficulty"] >= 2 else "."))
    return out


def write_cards(folder: str, S: Dict) -> None:
    y, mo, d, h, mi = S["date"]
    w = S["weather"]
    when = f"{y:04d}-{mo:02d}-{d:02d} {h:02d}:{mi:02d} local"
    sky = "clear" if w["overcast"] < 0.2 else ("scattered" if w["overcast"] < 0.5 else ("broken" if w["overcast"] < 0.8 else "overcast"))
    intel = {
        "vehicles": "vehicles", "bunker": "a prepared position (bunker with MG)", "infantry": "dismounted infantry",
        "convoy": "a vehicle column moving on roads", "garrison": "infantry occupying a building", "assault": "an infantry section with an IFV",
    }
    role_names = {"truck": "truck", "apc": "APC", "tank": "tank", "ifv": "IFV", "rifleman": "rifleman", "mg": "machine gunner", "at": "AT gunner"}

    tgt_lines = []
    for t in S["targets"]:
        what = ", ".join(role_names.get(r, r) for r in t["roles"])
        tgt_lines.append(f"| {t['id']} | {intel[t['kind']]} ({what}) | **{t['keypad']}** | {t['priority']} |")
    ip_lines = []
    for t in S["targets"]:
        for s in t["ips"]:
            flag = "" if not s["threats"] else f" ⚠ passes {', '.join(s['threats'])}"
            ip_lines.append(f"| {t['id']} | {s['ip']} | {s['heading_true']:03d}° T | {s['dist_nm']} NM | {s['ltl_offset']}°{' ✓' if s['laser_ok'] else ''}{flag} |")

    common = [
        f"**Event:** {S['level']}: {S['description']} · difficulty {S['difficulty']} · seed {S['seed']}",
        f"**Time:** {when} · {'NIGHT, moon ' + str(round(S['moon_illum']*100)) + '% lit' if S['night'] else 'day'} · time limit {S['time_limit_min']} min",
        f"**Weather:** sky {sky}, visibility about {w['vis_km']} km, wind {w['wind_dir']:03d}° at {w['wind_kt']} kt",
        f"**Call signs:** JTAC {S['callsigns']['jtac']} · aircraft {S['callsigns']['aircraft']}",
        f"**Laser code:** {S['laser_code']} · **TAD:** Discord · **Holding:** {S['holding']}",
        "",
        "**Authentication (challenge → reply):** " + " · ".join(f"{k}→{v}" for k, v in S["auth"].items()),
    ]

    jt = [f"# JTAC mission card", ""] + common + [
        "",
        "## Situation",
        "Intel is approximate: each target is somewhere in the keypad given (about 1.3 km square). Find it, fix it, then build the 9-line.",
        "",
        "| ID | Reported | Area | Priority |", "|---|---|---|---|", *tgt_lines,
        "",
        "## Threats (reported)", *_threat_lines(S, True),
        "",
        "## You",
        f"- Start near **{S['jtac']['mgrs']}** (Arma places you on nearby safe ground; confirm your own grid).",
        "- Plan two OPs and a fallback before you move (Volume 7 §4).",
        "- ROE: positive ID before every engagement. Civilians may be present." if S["civilians"]["count"] else "- ROE: positive ID before every engagement.",
        "",
        "## Suggested lines 1–3 (from the ops graphics; headings TRUE, convert to magnetic for the 9-line)",
        "| Target | IP | Heading | Distance | Offset from your LTL |", "|---|---|---|---|---|", *ip_lines,
        "",
        "Offsets are from your *start* position. Recompute once you've picked your OP. ✓ = inside the 10–45° laser window. ⚠ = the run-in passes inside the planning range of a reported threat.",
        "",
        "Injects may happen. You won't be told which.",
    ]
    if S["no_air"]:
        jt += ["", "**No aircraft this event.** Ground drills only."]

    dcs_wx = f"Date {y:04d}-{mo:02d}-{d:02d}, start {h:02d}:{mi:02d}; clouds {sky}; visibility {w['vis_km']} km; wind at ground {w['wind_dir']:03d}°/{w['wind_kt']} kt"
    pl = [f"# Pilot mission card", ""] + common + [
        "",
        "## Set in the DCS mission editor before the event",
        f"- {dcs_wx}. Match it so the moon and light agree with Arma.",
        f"- Loadout: {S['loadout']}.",
        f"- Laser code on the GBU-12s and the TGP: **{S['laser_code']}**.",
        "",
        "## Tasking",
        f"Check in with {S['callsigns']['jtac']} on Discord TAD. Hold at **{S['holding']}** above the terrain and outside the threat rings until cleared in.",
        "Targets are briefed by the JTAC. Don't attack anything without his clearance.",
        "",
        "## Threats (reported)", *_threat_lines(S, True),
        "",
        "## Rules",
        "- No release without CLEARED HOT / CLEARED TO ENGAGE.",
        "- Read back lines 4, 6 and restrictions.",
        "- Loss of comms: hold at the holding point until bingo; no attacks.",
        "- KNOCK IT OFF on Discord stops everything.",
    ]
    if S["no_air"]:
        pl = ["# Pilot mission card", "", "No aircraft this event (ground drills)."]
    with open(os.path.join(folder, "card_jtac.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(jt) + "\n")
    with open(os.path.join(folder, "card_pilot.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(pl) + "\n")


def generate(mode: str, difficulty: int, seed: Optional[int], out_root: str, injects_on: Optional[bool] = None) -> str:
    if seed is None:
        seed = random.SystemRandom().randrange(1, 100000)
    S = build(mode, difficulty, seed, injects_on)
    folder = os.path.join(out_root, f"{mode}_d{difficulty}_{seed}")
    os.makedirs(folder, exist_ok=True)
    write_sqf(os.path.join(folder, "scenario_data.sqf"), S)
    write_cards(folder, S)
    with open(os.path.join(folder, "answer_key.json"), "w", encoding="utf-8") as f:
        json.dump(S, f, indent=2)
    return folder


def main(argv: Optional[List[str]] = None) -> int:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap = argparse.ArgumentParser(description="Generate a self-running training scenario.")
    ap.add_argument("--mode", default="mission")
    ap.add_argument("--difficulty", type=int, default=2)
    ap.add_argument("--seed", type=int)
    ap.add_argument("--injects", choices=["on", "off", "default"], default="default")
    ap.add_argument("--out", default=os.path.join(root, "missions", "out"))
    ap.add_argument("--list", action="store_true")
    a = ap.parse_args(argv)
    if a.list:
        for k, v in MODES.items():
            print(f"{k:12} {v['level']:8} {v['desc']}")
        return 0
    inj = {"on": True, "off": False, "default": None}[a.injects]
    folder = generate(a.mode, a.difficulty, a.seed, a.out, inj)
    print(folder)
    return 0


if __name__ == "__main__":
    sys.exit(main())

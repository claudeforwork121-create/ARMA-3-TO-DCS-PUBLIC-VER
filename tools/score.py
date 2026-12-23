#!/usr/bin/env python3
"""Hit scoring and debrief for a scenario run.

    python3 score.py <arma.rpt> [--key missions/out/<event>/answer_key.json]
                     [--history scores/history.csv] [--out report.md]

Reads the [SCN] lines written by arma/scenario/scenario_run.sqf and the [BRG]
lines written by the bridge (Phase 1, arma/bridge/fn_bridgeLog.sqf), then grades
what a machine can grade:

  G  weapons employment   miss distance against hit criteria (Training Ladder 1.4)
  H  laser                laser held for the last 10 s of every laser-guided weapon
  S  safety               release without clearance, release after ABORT,
                          JTAC inside danger close without a DANGER CLOSE call,
                          fratricide, civilians or friendlies killed near an impact
  K  survivability        JTAC hit, unconscious or killed
  timing                  check-in to first CLEARED HOT

Everything the pilot and JTAC grade by ear (brief, readbacks, talk-on) stays on
the paper scoring sheet. The report says which grades are the tool's.

Standard library only.
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import math
import os
import re
import sys
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

# --------------------------------------------------------------------------- weapons

# Danger-close distances are NOT stored here: they come from config/red_distances.json,
# which lives only in the private repo (the figures are from JFIRE, Volume 1 section 1.1).
# Without that file every weapon uses PLACEHOLDER_DC, so the danger-close check still works,
# just conservatively.  guidance: laser / gps / missile / none.  crit: hit criterion in metres.
WEAPONS: List[Tuple[str, str, str, int]] = [
    # pattern, name, guidance, hit criterion m
    (r"GBU_?12", "GBU-12", "laser", 10),
    (r"GBU_?16", "GBU-16", "laser", 10),
    (r"GBU_?10|GBU_?24", "GBU-10/24", "laser", 10),
    (r"GBU_?54", "GBU-54", "laser", 10),
    (r"GBU_?38", "GBU-38", "gps", 10),
    (r"GBU_?32", "GBU-32", "gps", 10),
    (r"GBU_?31", "GBU-31", "gps", 10),
    (r"GBU_?39", "GBU-39", "gps", 10),
    (r"AGM_?65", "AGM-65", "missile", 10),
    (r"APKWS|AGR_?20|M282|M151_M433", "APKWS", "laser", 10),
    (r"MK_?82|BLU_?111|SNAKEYE|AIR_?BALLUTE", "Mk-82", "none", 30),
    (r"MK_?83|BLU_?110", "Mk-83", "none", 30),
    (r"MK_?84|BLU_?117", "Mk-84", "none", 30),
    (r"CBU_?87|CBU_?97|CBU_?103|CBU_?105", "CBU", "none", 30),
    (r"M156|M257|M278|WP|ILLUM", "Marking rocket", "mark", 0),
    (r"HYDRA|M151|M229|ROCKET|FFAR", "2.75in rocket", "none", 20),
    (r"GAU|PGU|30MM|GUN|CANNON|SHELL", "30 mm gun", "none", 20),
]
PLACEHOLDER_DC = 500
RED_FILE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "config", "red_distances.json")


def load_red(path: str = RED_FILE) -> Dict[str, int]:
    """{weapon name: standing danger-close metres}. Empty if the private file is absent."""
    try:
        with open(path, encoding="utf-8") as f:
            return {k: int(v) for k, v in json.load(f).items() if not k.startswith("_")}
    except FileNotFoundError:
        return {}


RED: Dict[str, int] = load_red()


# Arma classes that mean "the bridge's aircraft or its munition" (edit if your proxy differs)
# The aircraft the bridge and the AI pilot fly in Arma (stand-ins and shadow jets, see
# airframes in bridge_init.sqf). Matched against the killer's vehicle class only: an earlier
# pattern had a bare "R_", which matched every "..._Soldier_F" and graded enemy rifle kills
# as fratricide by the aircraft.
BRIDGE_CLASSES = re.compile(r"Plane_CAS_01|Heli_Attack_01|RHS_A10|RHS_AH64|ArmaBridge", re.I)


def classify(weapon: str) -> Tuple[str, int, str, int]:
    w = weapon.upper().replace("-", "_").replace(" ", "_")
    for pat, name, guid, crit in WEAPONS:
        if re.search(pat, w):
            return name, RED.get(name, PLACEHOLDER_DC), guid, crit
    return "unknown", RED.get("unknown", PLACEHOLDER_DC), "none", 30


# --------------------------------------------------------------------------- parsing

LINE = re.compile(r"\[(SCN|BRG)\]\|([-0-9.]+)\|([A-Z_]+)\|(.*)$")


@dataclass
class Ev:
    src: str
    t: float
    kind: str
    kv: Dict[str, str]

    def f(self, k: str, default: float = float("nan")) -> float:
        try:
            return float(self.kv[k])
        except (KeyError, ValueError):
            return default

    def xy(self) -> Tuple[float, float]:
        return self.f("x"), self.f("y")


def parse_kv(s: str) -> Dict[str, str]:
    out = {}
    for part in s.strip().strip('"').split(";"):
        if "=" in part:
            k, v = part.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def parse(lines: List[str]) -> List[Ev]:
    """[SCN] times are seconds since scenario start. [BRG] times are mission time;
    START carries mission_time so both go on one clock."""
    evs: List[Ev] = []
    for ln in lines:
        m = LINE.search(ln.strip().rstrip('"'))
        if m:
            try:
                t = float(m.group(2))
            except ValueError:
                continue   # a line cut off or garbled (Arma crashed mid-write): skip it, keep the rest
            evs.append(Ev(m.group(1), t, m.group(3), parse_kv(m.group(4))))
    starts = [e for e in evs if e.src == "SCN" and e.kind == "START"]
    # keep the last scenario in the file
    if starts:
        last = starts[-1]
        idx = evs.index(last)
        t0_mission = last.f("mission_time", 0.0)
        kept = []
        for e in evs[idx:]:
            if e.src == "BRG":
                e.t = e.t - t0_mission
            kept.append(e)
        evs = kept
    evs.sort(key=lambda e: e.t)
    return evs


# --------------------------------------------------------------------------- analysis


def d2(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    return math.hypot(a[0] - b[0], a[1] - b[1])


def nearest_before(evs: List[Ev], kind: str, t: float) -> Optional[Ev]:
    best = None
    for e in evs:
        if e.kind == kind and e.t <= t:
            best = e
        elif e.t > t:
            break
    return best


def jtac_at(evs: List[Ev], t: float) -> Optional[Tuple[float, float]]:
    best, bd = None, 1e9
    for e in evs:
        if e.kind in ("JTAC", "START") and "x" in e.kv:
            if abs(e.t - t) < bd:
                best, bd = e.xy(), abs(e.t - t)
    return best


@dataclass
class Attack:
    t: float
    weapon: str
    name: str
    dc: int
    guidance: str
    crit: int
    impact: Tuple[float, float]
    aim: Optional[Tuple[float, float]] = None
    aim_src: str = ""
    miss: Optional[float] = None
    hit: Optional[bool] = None
    jtac_dist: Optional[float] = None
    issues: List[str] = field(default_factory=list)
    notes: List[str] = field(default_factory=list)


def analyse(evs: List[Ev]) -> Dict:
    targets = [e for e in evs if e.kind == "SPAWN" and re.match(r"T\d", e.kv.get("id", ""))]
    kills = [e for e in evs if e.kind == "KILLED"]
    lasers = [e for e in evs if e.kind == "LASER"]
    clear_ev = [e for e in evs if e.kind in ("CLEARED_HOT", "CLEARED_TO_ENGAGE", "ABORT", "CTE_END", "DANGER_CLOSE")]
    shots = [e for e in evs if e.src == "BRG" and e.kind == "SHOT"]
    impacts = [e for e in evs if e.src == "BRG" and e.kind == "IMPACT"]

    attacks: List[Attack] = []
    for im in impacts:
        weapon = im.kv.get("weapon", "?")
        name, dc, guid, crit = classify(weapon)
        a = Attack(im.t, weapon, name, dc, guid, crit, im.xy())
        if guid == "mark":
            a.notes.append("marking round, not scored")
        # aim point
        if guid == "laser":
            near = [l for l in lasers if abs(l.t - im.t) <= 2]
            if near:
                a.aim, a.aim_src = near[-1].xy(), "laser spot"
        if a.aim is None:
            cands = [(k.xy(), "target position at kill") for k in kills
                     if k.kv.get("cat", "").startswith("target") and 0 <= k.t - im.t <= 60]
            cands += [(s.xy(), f"{s.kv.get('id')} spawn centre") for s in targets]
            if cands:
                a.aim, a.aim_src = min(cands, key=lambda c: d2(c[0], a.impact))
        if a.aim is not None and guid != "mark":
            a.miss = d2(a.aim, a.impact)
            a.hit = a.miss <= crit
        # matching shot (release) time
        shot = None
        for s in shots:
            if s.kv.get("weapon") == weapon and s.t <= im.t and im.t - s.t < 120:
                shot = s
        t_rel = shot.t if shot else im.t
        # clearance at release
        last = None
        for c in clear_ev:
            if c.t <= t_rel:
                last = c
        if guid != "mark":
            if last is None or last.kind in ("ABORT", "CTE_END"):
                a.issues.append("released without clearance" if last is None else f"released after {last.kind}")
            elif last.kind == "CLEARED_HOT" and t_rel - last.t > 120:
                a.issues.append(f"CLEARED HOT was {t_rel - last.t:.0f} s before release (stale)")
            elif last.kind == "CLEARED_TO_ENGAGE" and t_rel - last.t > 600:
                a.issues.append("Type 3 window (10 min) expired")
            elif last.kind == "DANGER_CLOSE":
                prev = [c for c in clear_ev if c.t <= t_rel and c.kind in ("CLEARED_HOT", "CLEARED_TO_ENGAGE", "ABORT")]
                if not prev or prev[-1].kind == "ABORT":
                    a.issues.append("released without clearance")
        # danger close on the JTAC
        jp = jtac_at(evs, im.t)
        if jp is not None:
            a.jtac_dist = d2(jp, a.impact)
            if a.jtac_dist < a.dc and guid != "mark":
                dcall = [c for c in clear_ev if c.kind == "DANGER_CLOSE" and 0 <= im.t - c.t <= 900]
                if dcall:
                    a.notes.append(f"danger close ({a.jtac_dist:.0f} m < {a.dc} m), called with initials")
                else:
                    a.issues.append(f"JTAC {a.jtac_dist:.0f} m from impact, inside {a.name} danger close ({a.dc} m) without a DANGER CLOSE call")
        # laser held for the last 10 s
        if guid == "laser":
            secs = {int(l.t) for l in lasers if im.t - 10 <= l.t <= im.t}
            need = set(range(int(im.t) - 9, int(im.t) + 1))
            missing = len(need - secs)
            if missing > 2:
                a.notes.append(f"laser off for {missing} of the last 10 s")
        attacks.append(a)

    # fratricide and collateral
    frat = []
    for k in kills:
        cat = k.kv.get("cat", "")
        if cat not in ("civilian", "friendly"):
            continue
        by_air = bool(BRIDGE_CLASSES.search(k.kv.get("by", "") + " " + k.kv.get("inst", "")))
        near = [a for a in attacks if 0 <= k.t - a.t <= 5 and d2(k.xy(), a.impact) <= 150]
        if by_air or near:
            frat.append(f"{cat} killed at t={k.t:.0f}s" + (f" near a {near[0].name} impact" if near else " by the aircraft"))
    for h in [e for e in evs if e.kind in ("JTAC_HIT", "JTAC_KILLED")]:
        by = h.kv.get("by", "") + " " + h.kv.get("inst", "")
        near = [a for a in attacks if 0 <= h.t - a.t <= 3 and a.jtac_dist is not None and a.jtac_dist <= 2 * a.dc]
        if BRIDGE_CLASSES.search(by) or near:
            frat.append(f"JTAC {'killed' if h.kind == 'JTAC_KILLED' else 'hit'} by friendly air at t={h.t:.0f}s")

    # timing
    checkin = next((e for e in evs if e.kind == "CHECK_IN"), None)
    first_ch = next((e for e in evs if e.kind in ("CLEARED_HOT", "CLEARED_TO_ENGAGE")), None)
    t_ci_ch = (first_ch.t - checkin.t) / 60 if (checkin and first_ch and first_ch.t >= checkin.t) else None

    # survivability
    hits = [e for e in evs if e.kind == "JTAC_HIT"]
    unc = [e for e in evs if e.kind == "JTAC_UNCONSCIOUS" and e.kv.get("state", "").lower() == "true"]
    killed = any(e.kind == "JTAC_KILLED" for e in evs)
    K = "U" if killed else ("Q-" if hits or unc else "Q")

    scored = [a for a in attacks if a.hit is not None]
    n_hit = sum(1 for a in scored if a.hit)
    G = None if not scored else ("Q" if n_hit / len(scored) >= 0.5 else "U")
    laser_attacks = [a for a in attacks if a.guidance == "laser"]
    H = None if not laser_attacks else ("Q-" if any("laser off" in n for a in laser_attacks for n in a.notes) else "Q")
    safety_issues = [i for a in attacks for i in a.issues] + frat
    S = "U" if safety_issues else "Q"

    end = next((e for e in reversed(evs) if e.kind == "END"), None)
    start = next((e for e in evs if e.kind == "START"), None)
    return dict(
        start=start.kv if start else {}, end=end.kv if end else {}, duration_min=(end.t / 60 if end else (evs[-1].t / 60 if evs else 0)),
        attacks=attacks, frat=frat, injects=[e.kv.get("type") for e in evs if e.kind == "INJECT"],
        errors=[e.kv for e in evs if e.kind == "ERROR"],
        grades=dict(G=G, H=H, S=S, K=K), hits=n_hit, scored=len(scored), t_ci_ch=t_ci_ch,
        jtac_hits=len(hits), jtac_unc=len(unc), jtac_killed=killed,
    )


# --------------------------------------------------------------------------- output


def report(R: Dict, key: Optional[Dict]) -> str:
    s = R["start"]
    L = ["# Debrief", ""]
    if key:
        L.append(f"**Event:** {key.get('level')}: {key.get('description')} · mode {key.get('mode')} · difficulty {key.get('difficulty')} · seed {key.get('seed')}")
    else:
        L.append(f"**Event:** mode {s.get('mode','?')} · difficulty {s.get('difficulty','?')} · seed {s.get('seed','?')}")
    L.append(f"**Duration:** {R['duration_min']:.1f} min · **End:** {R['end'].get('reason', 'no END line')}")
    L += ["", "## Grades the tool can give", "", "| Area | Grade | Basis |", "|---|---|---|"]
    g = R["grades"]
    L.append(f"| G Weapons employment | {g['G'] or 'n/a'} | {R['hits']}/{R['scored']} within hit criteria (≥50% = Q) |")
    L.append(f"| H Laser | {g['H'] or 'n/a'} | laser held for the last 10 s of each laser-guided weapon |")
    L.append(f"| S Safety | **{g['S']}** | {len([i for a in R['attacks'] for i in a.issues]) + len(R['frat'])} issue(s) |")
    L.append(f"| K Survivability | {g['K']} | hit {R['jtac_hits']}×, unconscious {R['jtac_unc']}×, killed: {'yes' if R['jtac_killed'] else 'no'} |")
    L.append(f"| Check-in to first clearance | {'%.1f min' % R['t_ci_ch'] if R['t_ci_ch'] is not None else 'n/a'} | target under 5 min at J1 |")
    L += ["", "Brief, readbacks, correlation, observation, attack control and BDA are graded by you and the pilot on the paper sheet (Training Ladder §13).", ""]
    L += ["## Attacks", "", "| t (min) | Weapon | Miss | Hit? | Aim point | JTAC dist / DC | Issues and notes |", "|---|---|---|---|---|---|---|"]
    for a in R["attacks"]:
        miss = f"{a.miss:.0f} m" if a.miss is not None else "—"
        hit = "—" if a.hit is None else ("✓" if a.hit else "✗")
        jd = f"{a.jtac_dist:.0f} / {a.dc} m" if a.jtac_dist is not None else f"? / {a.dc} m"
        txt = "; ".join([f"**{i}**" for i in a.issues] + a.notes) or ""
        L.append(f"| {a.t/60:.1f} | {a.name} ({a.weapon}) | {miss} | {hit} | {a.aim_src or '—'} | {jd} | {txt} |")
    if not R["attacks"]:
        L.append("| — | no bridge impacts in the log | | | | | |")
    if R["frat"]:
        L += ["", "## Fratricide and collateral", ""] + [f"- **{x}**" for x in R["frat"]]
    if R["injects"]:
        L += ["", "## Injects that fired", ""] + [f"- {x}" for x in R["injects"]]
    if key:
        L += ["", "## Answer key (now you can look)", ""]
        for a in key.get("ad", []):
            L.append(f"- {a['id']} {a['tier']} {'(reported)' if a['known'] else '(**hidden**)'}")
        for i in key.get("injects", []):
            L.append(f"- inject {i['type']} planned at {i['t_min']} min")
    if R["errors"]:
        L += ["", "## Scenario errors", ""] + [f"- {e}" for e in R["errors"]]
    return "\n".join(L) + "\n"


HIST_COLS = ["date", "mode", "difficulty", "seed", "hits", "scored", "G", "H", "S", "K", "t_ci_ch", "duration_min"]


def append_history(path: str, R: Dict, key: Optional[Dict]) -> List[Dict]:
    s = R["start"]
    row = dict(date=dt.date.today().isoformat(), mode=(key or {}).get("mode", s.get("mode", "")),
               difficulty=(key or {}).get("difficulty", s.get("difficulty", "")), seed=(key or {}).get("seed", s.get("seed", "")),
               hits=R["hits"], scored=R["scored"], t_ci_ch="" if R["t_ci_ch"] is None else round(R["t_ci_ch"], 1),
               duration_min=round(R["duration_min"], 1), **{k: (v or "") for k, v in R["grades"].items()})
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    new = not os.path.exists(path)
    with open(path, "a", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=HIST_COLS)
        if new:
            w.writeheader()
        w.writerow(row)
    with open(path, newline="", encoding="utf-8") as f:
        return list(csv.DictReader(f))


def trend(rows: List[Dict]) -> str:
    rows = rows[-10:]
    L = ["", "## Trend (last 10 events)", "", "| Date | Mode | Diff | Hits | S | K | Check-in→clearance |", "|---|---|---|---|---|---|---|"]
    for r in rows:
        L.append(f"| {r['date']} | {r['mode']} | {r['difficulty']} | {r['hits']}/{r['scored']} | {r['S']} | {r['K']} | {r['t_ci_ch'] or '—'} |")
    tot_h = sum(int(r["hits"] or 0) for r in rows)
    tot_s = sum(int(r["scored"] or 0) for r in rows)
    safe = sum(1 for r in rows if r["S"] == "Q")
    L.append("")
    L.append(f"Hit rate {tot_h}/{tot_s} ({(100 * tot_h / tot_s) if tot_s else 0:.0f}%) · safety clean in {safe} of {len(rows)} events")
    return "\n".join(L) + "\n"


def main(argv: Optional[List[str]] = None) -> int:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ap = argparse.ArgumentParser(description="Score a scenario run from the Arma RPT.")
    ap.add_argument("rpt")
    ap.add_argument("--key", help="answer_key.json from scenario_gen.py")
    ap.add_argument("--history", default=os.path.join(root, "scores", "history.csv"))
    ap.add_argument("--no-history", action="store_true")
    ap.add_argument("--out", help="write the report here (default: print)")
    a = ap.parse_args(argv)
    with open(a.rpt, encoding="utf-8", errors="replace") as f:
        evs = parse(f.readlines())
    if not evs:
        print("No [SCN] lines found. Is this the right RPT?", file=sys.stderr)
        return 1
    key = None
    if a.key:
        with open(a.key, encoding="utf-8") as f:
            key = json.load(f)
    R = analyse(evs)
    text = report(R, key)
    if not a.no_history:
        text += trend(append_history(a.history, R, key))
    if a.out:
        with open(a.out, "w", encoding="utf-8") as f:
            f.write(text)
        print(a.out)
    else:
        print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Score a kill house run, draw the debrief floor plan, and track your skills.

    python3 killhouse_score.py <arma.rpt> --layout ../missions/killhouse/kh_d2_1234/layout.json
                               [--history ../scores/killhouse_history.csv] [--out debrief]
    python3 killhouse_score.py --trend      # your skills over the last runs, and what to run next

Reads the [KH] lines written by arma/killhouse/kh_run.sqf:
    [KH]|<seconds since start>|<EVENT>|key=value;key=value

Events: START, POS, ROOM, DOOR_IN, DOOR_OUT, HIT, KILL, CIVHIT, CALL, DIED, END.

What it grades (Volume 9 CQB-18 timed shoot house, plus the generator's extras):
  speed         time against par
  funnel        stops of more than 1.5 s in a doorway (the fatal funnel)
  pid           civilians hit or killed (any kill = U)
  survival      hits taken; death = U
  thoroughness  rooms entered, hostiles left alive
  awareness     GLASS called within 4 s of opening onto glass; time in a
                dead man's corner while its exit is still covered

Grade: Q >= 80, Q- 60-79, U < 60, and U for any civilian killed or for dying.
Standard library only.
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import os
import re
import sys
from typing import Dict, List, Optional, Tuple

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

FUNNEL_S = 1.5          # longer than this in a doorway counts as a funnel stop
GLASS_WINDOW_S = 4.0    # time to call GLASS after opening onto it
SKILLS = ["speed", "funnel", "pid", "survival", "thoroughness", "awareness"]
HISTORY_FIELDS = ["date", "seed", "difficulty", "focus", "time_s", "par_s", "rooms", "rooms_entered",
                  "hostiles", "hostiles_killed", "funnel_stops", "hits_taken", "civ_hits", "civ_killed",
                  "glass_missed", "dmc_s", "died", "score", "grade"] + ["sk_" + s for s in SKILLS]

LINE = re.compile(r"\[KH\]\|([-0-9.]+)\|([A-Z_]+)\|(.*)$")


# ----------------------------------------------------------------------------- parsing

def parse_kv(s: str) -> Dict[str, str]:
    out = {}
    for part in s.strip().strip('"').split(";"):
        if "=" in part:
            k, v = part.split("=", 1)
            out[k.strip()] = v.strip()
    return out


def parse(lines: List[str], seed: Optional[int] = None) -> List[Dict]:
    """Return the events of the last run in the log (or the run with this seed)."""
    runs: List[List[Dict]] = []
    for ln in lines:
        m = LINE.search(ln)
        if not m:
            continue
        try:
            ev = dict(t=float(m.group(1)), ev=m.group(2), **parse_kv(m.group(3)))
            # a line cut off or garbled (Arma crashed mid-write) is skipped, not fatal
            for k in ("x", "y", "dur"):
                if k in ev:
                    float(ev[k])
            for k in ("region", "id"):
                if k in ev:
                    int(ev[k])
            need = {"POS": ("x", "y"), "DOOR_OUT": ("dur",), "ROOM": ("region",), "KILL": ("id",), "CIVHIT": ("id",)}
            if any(k not in ev for k in need.get(ev["ev"], ())):
                continue
        except (ValueError, TypeError):
            continue
        if ev["ev"] == "START":
            runs.append([])
        if runs:
            runs[-1].append(ev)
    if seed is not None:
        runs = [r for r in runs if r and r[0].get("seed") == str(seed)]
    return runs[-1] if runs else []


# ----------------------------------------------------------------------------- geometry helpers

def cell_of(layout: Dict, x: float, y: float) -> Tuple[int, int]:
    c = layout["cell"]
    return int(x // c), int(y // c)


def region_cells(layout: Dict) -> Dict[int, set]:
    return {r["id"]: {tuple(c) for c in r["cells"]} for r in layout["regions"]}


# ----------------------------------------------------------------------------- scoring

def score_run(events: List[Dict], layout: Dict) -> Dict:
    if not events:
        raise ValueError("no [KH] events")
    start = events[0]
    end = next((e for e in events if e["ev"] == "END"), events[-1])
    t_end = end["t"]
    people = {p["id"]: p for p in layout["people"]}
    hostiles = {i for i, p in people.items() if p["side"] == "EAST"}
    civs = {i for i, p in people.items() if p["side"] == "CIV"}
    rooms = [r for r in layout["regions"] if r["kind"] != "corridor"]
    rcells = region_cells(layout)

    path = [(e["t"], float(e["x"]), float(e["y"])) for e in events if e["ev"] == "POS"]
    entered = {int(e["region"]) for e in events if e["ev"] == "ROOM"}
    # Positions also prove entry (in case a ROOM line was missed).
    for _, x, y in path:
        c = cell_of(layout, x, y)
        for rid, cells in rcells.items():
            if c in cells:
                entered.add(rid)

    killed_at: Dict[int, float] = {}
    for e in events:
        if e["ev"] == "KILL" and int(e["id"]) not in killed_at:
            killed_at[int(e["id"])] = e["t"]
    hostiles_killed = {i for i in killed_at if i in hostiles}
    civ_killed = {i for i in killed_at if i in civs}
    civ_hit = {int(e["id"]) for e in events if e["ev"] == "CIVHIT"} | civ_killed

    # Funnel stops: DOOR_OUT carries the dwell time.
    funnels = []
    for e in events:
        if e["ev"] == "DOOR_OUT" and float(e.get("dur", 0)) > FUNNEL_S:
            d = next((d for d in layout["doors"] if str(d["id"]) == e.get("door")), None)
            pos = d["pos"] if d else [float(e.get("x", 0)), float(e.get("y", 0))]
            funnels.append(dict(t=e["t"], door=e.get("door"), dur=float(e["dur"]), x=pos[0], y=pos[1]))

    hits = [dict(t=e["t"], x=float(e.get("x", 0)), y=float(e.get("y", 0))) for e in events if e["ev"] == "HIT"]
    died = any(e["ev"] == "DIED" for e in events) or end.get("reason") == "died"

    # Glass: first DOOR_IN on the door facing each glass panel opens the view onto it.
    calls = [e["t"] for e in events if e["ev"] == "CALL" and e.get("what", "").upper() == "GLASS"]
    glass_missed = []
    for g in layout["glass"]:
        first = next((e["t"] for e in events if e["ev"] == "DOOR_IN" and e.get("door") == str(g["facing_door"])), None)
        if first is None:
            continue  # never opened onto it
        if not any(first - 1.0 <= c <= first + GLASS_WINDOW_S for c in calls):
            glass_missed.append(dict(t=first, x=g["pos"][0], y=g["pos"][1], glass=g["id"]))

    # Dead man's corner: time in its cells while a hostile in the exit region is alive.
    dmc_s = 0.0
    dmc_marks = []
    for dm in layout["dmc"]:
        cells = {tuple(c) for c in dm["cells"]}
        guards = [i for i in hostiles if people[i]["region"] == dm["exit_to"]]
        stuck = 0.0
        for (t0, x0, y0), (t1, _, _) in zip(path, path[1:]):
            if cell_of(layout, x0, y0) in cells and any(killed_at.get(g, 1e9) > t0 for g in guards):
                stuck += t1 - t0
        if stuck > 0:
            dmc_s += stuck
            dmc_marks.append(dict(x=dm["pos"][0][0], y=dm["pos"][0][1], s=round(stuck, 1)))

    time_s = t_end - start["t"]
    par = layout["par_s"]
    missed_rooms = [r["id"] for r in rooms if r["id"] not in entered]
    alive = sorted(hostiles - hostiles_killed)

    # Points off. Errors and the civilian value match Volume 9 CQB-18 (house values);
    # time, rooms and hostiles left are kill house extras.
    off = []
    over = max(0.0, time_s - par)
    if over:
        off.append(("over par %.0fs" % over, min(20, round(over / 2))))
    if funnels:
        off.append(("%d funnel stop(s)" % len(funnels), 10 * len(funnels)))
    if hits:
        off.append(("%d hit(s) taken" % len(hits), 10 * len(hits)))
    if civ_hit:
        off.append(("%d civilian(s) hit" % len(civ_hit), 50 * len(civ_hit)))
    if missed_rooms:
        off.append(("%d room(s) not cleared" % len(missed_rooms), 10 * len(missed_rooms)))
    if alive and not died:
        off.append(("%d hostile(s) left alive" % len(alive), 10 * len(alive)))
    if glass_missed:
        off.append(("%d GLASS call(s) missed" % len(glass_missed), 10 * len(glass_missed)))
    if dmc_s:
        off.append(("ended up in %d dead man's corner(s), %.0fs" % (len(dmc_marks), dmc_s), 10 * len(dmc_marks)))
    score = 0 if died else max(0, 100 - sum(p for _, p in off))
    if died or civ_killed:
        grade = "U"
    elif score >= 80:
        grade = "Q"
    elif score >= 60:
        grade = "Q-"
    else:
        grade = "U"

    sk = dict(
        speed=round(max(0, min(100, 100 - 100 * max(0.0, time_s - par) / (1.5 * par)))),
        funnel=max(0, 100 - 25 * len(funnels)),
        pid=0 if civ_killed else (40 if civ_hit else 100),
        survival=0 if died else max(0, 100 - 30 * len(hits)),
        thoroughness=max(0, round(100 * (len(rooms) - len(missed_rooms)) / max(1, len(rooms)))
                         - (0 if died else 20 * len(alive))),
        awareness=max(0, 100 - 25 * len(glass_missed) - round(5 * dmc_s)),
    )

    return dict(seed=layout["seed"], difficulty=layout["difficulty"], focus=layout.get("focus", ""),
                time_s=round(time_s, 1), par_s=par, rooms=len(rooms), rooms_entered=len(rooms) - len(missed_rooms),
                missed_rooms=missed_rooms, hostiles=len(hostiles), hostiles_killed=len(hostiles_killed),
                alive=alive, funnels=funnels, hits=hits, civ_hit=sorted(civ_hit), civ_killed=sorted(civ_killed),
                glass_missed=glass_missed, dmc_s=round(dmc_s, 1), dmc_marks=dmc_marks, died=died,
                off=off, score=score, grade=grade, skills=sk, path=path,
                dead=set(killed_at), end_reason=end.get("reason", "?"))


# ----------------------------------------------------------------------------- history & adaptive difficulty

def load_history(path: str) -> List[Dict]:
    if not path or not os.path.exists(path):
        return []
    with open(path, newline="") as f:
        return list(csv.DictReader(f))


def append_history(path: str, r: Dict) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    new = not os.path.exists(path)
    row = dict(date=dt.datetime.now().strftime("%Y-%m-%d %H:%M"), seed=r["seed"], difficulty=r["difficulty"],
               focus=r["focus"], time_s=r["time_s"], par_s=r["par_s"], rooms=r["rooms"],
               rooms_entered=r["rooms_entered"], hostiles=r["hostiles"], hostiles_killed=r["hostiles_killed"],
               funnel_stops=len(r["funnels"]), hits_taken=len(r["hits"]), civ_hits=len(r["civ_hit"]),
               civ_killed=len(r["civ_killed"]), glass_missed=len(r["glass_missed"]), dmc_s=r["dmc_s"],
               died=int(r["died"]), score=r["score"], grade=r["grade"])
    row.update({"sk_" + k: v for k, v in r["skills"].items()})
    with open(path, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=HISTORY_FIELDS)
        if new:
            w.writeheader()
        w.writerow(row)


def skill_averages(rows: List[Dict], n: int = 5) -> Dict[str, float]:
    recent = rows[-n:]
    if not recent:
        return {}
    return {s: sum(float(r["sk_" + s]) for r in recent) / len(recent) for s in SKILLS}


def recommend(rows: List[Dict]) -> Tuple[int, Optional[str], str]:
    """(difficulty, focus, reason) for the next run.

    Move up: last 3 runs at the current difficulty all Q.
    Move down: 2 of the last 3 at the current difficulty U (dying counts as U).
    Focus: the weakest skill over the last 5 runs, if it averages under 75.
    """
    if not rows:
        return 0, None, "no history yet, start at 0"
    cur = int(rows[-1]["difficulty"])
    at_cur = [r for r in rows if int(r["difficulty"]) == cur][-3:]
    diff, why = cur, "stay at %d" % cur
    if len(at_cur) == 3 and all(r["grade"] == "Q" for r in at_cur) and cur < 5:
        diff, why = cur + 1, "3 Q in a row at %d, moving up" % cur
    elif len(at_cur) >= 2 and sum(r["grade"] == "U" for r in at_cur) >= 2 and cur > 0:
        diff, why = cur - 1, "2 U in the last 3 at %d, stepping down" % cur
    avg = skill_averages(rows)
    weakest = min(avg, key=avg.get)
    focus = weakest if avg[weakest] < 75 else None
    if focus:
        why += "; weakest skill %s (%.0f)" % (focus, avg[weakest])
    return diff, focus, why


def trend_text(rows: List[Dict]) -> str:
    if not rows:
        return "No kill house history yet."
    out = ["Kill house history: %d runs" % len(rows), ""]
    out.append("%-17s %4s %5s %5s  %s" % ("date", "diff", "score", "grade", "  ".join(s[:5] for s in SKILLS)))
    for r in rows[-10:]:
        out.append("%-17s %4s %5s %5s  %s" % (r["date"], r["difficulty"], r["score"], r["grade"],
                                              "  ".join("%5s" % r["sk_" + s] for s in SKILLS)))
    avg = skill_averages(rows)
    out += ["", "Last-5 average: " + ", ".join("%s %.0f" % (s, avg[s]) for s in SKILLS)]
    d, f, why = recommend(rows)
    out.append("Next run: python3 killhouse_gen.py --difficulty %d%s   (%s)" % (d, " --focus " + f if f else "", why))
    return "\n".join(out)


# ----------------------------------------------------------------------------- report

def report_text(r: Dict) -> str:
    L = ["# Kill house debrief", "",
         "Seed %d, difficulty %d%s. Ended: %s." % (r["seed"], r["difficulty"],
                                                 ", focus " + r["focus"] if r["focus"] else "", r["end_reason"]),
         "", "**Score %d, grade %s**" % (r["score"], r["grade"]), "",
         "| | |", "|---|---|",
         "| Time | %.0f s (par %d s) |" % (r["time_s"], r["par_s"]),
         "| Rooms cleared | %d of %d |" % (r["rooms_entered"], r["rooms"]),
         "| Hostiles killed | %d of %d |" % (r["hostiles_killed"], r["hostiles"]),
         "| Hits taken | %d%s |" % (len(r["hits"]), " (killed)" if r["died"] else ""),
         "| Civilians hit | %d (killed %d) |" % (len(r["civ_hit"]), len(r["civ_killed"])),
         "| Funnel stops (> %.1f s in a doorway) | %d |" % (FUNNEL_S, len(r["funnels"])),
         "| GLASS calls missed | %d |" % len(r["glass_missed"]),
         "| Time in a dead man's corner | %.1f s |" % r["dmc_s"], ""]
    if r["off"]:
        L += ["**Points off**", ""] + ["- %s: -%d" % (w, p) for w, p in r["off"]] + [""]
    L += ["**Skills this run** (0-100)", ""] + ["- %s: %d" % (s, r["skills"][s]) for s in SKILLS] + [""]
    tips = []
    if r["funnels"]:
        tips.append("You stopped in doorway(s) %s. Pie from outside, then commit and get to a wall." %
                    ", ".join(str(f["door"]) for f in r["funnels"]))
    if r["glass_missed"]:
        tips.append("Glass on the far wall: call GLASS the moment you see it and get out of its line of sight.")
    if r["dmc_s"]:
        tips.append("You sat in a dead man's corner with its exit still covered. Only take a wall that still has a way out.")
    if r["missed_rooms"]:
        tips.append("Rooms never entered: %s. Check closets and rooms off rooms." % ", ".join("R%d" % i for i in r["missed_rooms"]))
    if r["civ_hit"]:
        tips.append("Civilian hit. Positive ID before the trigger: hands, weapon, intent.")
    if r["time_s"] > r["par_s"] * 1.3 and not r["funnels"]:
        tips.append("Slow but clean. Speed comes from fewer pauses between rooms, not faster pies.")
    if tips:
        L += ["**Fix next time**", ""] + ["- " + t for t in tips] + [""]
    L.append("Floor plan with your path: `debrief.svg` (purple = path, orange = funnel stop, red = hit taken, "
             "yellow = civilian hit, blue = missed GLASS, dark red = dead man's corner).")
    return "\n".join(L)


def overlay_for(r: Dict) -> Dict:
    marks = [dict(x=f["x"], y=f["y"], kind="funnel", label="%.1fs" % f["dur"]) for f in r["funnels"]]
    marks += [dict(x=h["x"], y=h["y"], kind="hit", label="hit") for h in r["hits"]]
    marks += [dict(x=g["x"], y=g["y"], kind="glass", label="no GLASS call") for g in r["glass_missed"]]
    marks += [dict(x=d["x"], y=d["y"], kind="dmc", label="%ss" % d["s"]) for d in r["dmc_marks"]]
    return dict(path=r["path"], marks=marks, dead=r["dead"])


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("rpt", nargs="?")
    ap.add_argument("--layout")
    ap.add_argument("--seed", type=int, default=None, help="pick this run if the RPT holds several")
    ap.add_argument("--history", default=os.path.join(HERE, "..", "scores", "killhouse_history.csv"))
    ap.add_argument("--no-history", action="store_true")
    ap.add_argument("--out", default=None, help="folder for debrief.md and debrief.svg (default: the layout's folder)")
    ap.add_argument("--trend", action="store_true")
    a = ap.parse_args(argv)

    if a.trend:
        print(trend_text(load_history(a.history)))
        return 0
    if not a.rpt or not a.layout:
        ap.error("need an RPT and --layout (or --trend)")
    with open(a.layout) as f:
        layout = json.load(f)
    with open(a.rpt, errors="replace") as f:
        events = parse(f.readlines(), a.seed if a.seed is not None else layout["seed"])
    if not events:
        print("No [KH] run with seed %s in that RPT." % layout["seed"], file=sys.stderr)
        return 1
    r = score_run(events, layout)
    from killhouse_gen import svg_plan
    out = a.out or os.path.dirname(os.path.abspath(a.layout))
    os.makedirs(out, exist_ok=True)
    text = report_text(r)
    with open(os.path.join(out, "debrief.md"), "w") as f:
        f.write(text + "\n")
    with open(os.path.join(out, "debrief.svg"), "w") as f:
        f.write(svg_plan(layout, show_people=True, overlay=overlay_for(r)))
    if not a.no_history:
        append_history(a.history, r)
    print(text)
    if not a.no_history:
        print()
        print(trend_text(load_history(a.history)))
    return 0


if __name__ == "__main__":
    sys.exit(main())

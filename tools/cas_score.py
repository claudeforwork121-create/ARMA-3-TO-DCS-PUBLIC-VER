#!/usr/bin/env python3
"""Debrief for AI CAS pilot and ISR sessions (docs/design/ai-cas-pilot.md section 10).

    python3 cas_score.py <arma.rpt> [--voice-log voice/cas_log.txt]
                         [--history scores/cas_history.csv] [--out report.md]

Reads the [CAS] / [ISR] lines that arma/ai_cas writes to the RPT, plus the voice
service's cas_log.txt (one "[CAS] {json}" line per pilot-brain event: readbacks,
mistakes caught or missed, clearances). Grades what a machine can grade:

  runs        pushes, IN calls, releases, dry passes, aborts, defending
  hits        miss distance per release against the house hit criteria below
  safety      any release without "cleared hot" (must be zero), impacts close to you
  mistakes    pilot mistakes you caught / missed, and how long catching took
  ISR         launches, tier, lost links, BDA calls

Hit criteria and the "close to you" distance are house rules for this game, not
real-world data. Standard library only.
"""
from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import os
import re
import sys
from typing import Dict, List, Optional

HIT_M = {"lgb": 10, "bomb": 30, "gun": 15}
CLOSE_M = 500            # house rule: any impact this close to you gets flagged for the debrief

LINE = re.compile(r"\[(CAS|ISR)\]\|([\d.]+)\|([A-Za-z_]+)\|(.*)$")


def parse_rpt(lines: List[str]) -> List[Dict]:
    out = []
    for ln in lines:
        m = LINE.search(ln.strip().strip('"'))
        if not m:
            continue
        kv = {}
        for part in m.group(4).split(";"):
            if "=" in part:
                k, v = part.split("=", 1)
                kv[k] = v
        try:
            t = float(m.group(2))
        except ValueError:
            continue   # a line cut off or garbled (Arma crashed mid-write): skip it, keep the rest
        out.append({**kv, "src": m.group(1), "t": t, "line": m.group(3)})
    return out


def parse_voice(lines: List[str]) -> List[Dict]:
    out = []
    for ln in lines:
        i = ln.find("{")
        if ln.startswith("[CAS]") and i >= 0:
            try:
                out.append(json.loads(ln[i:]))
            except ValueError:
                pass
    return out


def num(x, default=None):
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


def analyse(rpt: List[Dict], voice: List[Dict]) -> Dict:
    R: Dict = {"pushes": 0, "ins": 0, "releases": [], "dry": 0, "aborts": 0, "defending": 0, "lost": False,
               "clearance_ignored": 0, "release_without_clearance": 0, "impacts": [],
               "mistakes": [], "isr": {"launches": [], "lost_link": 0, "bda": 0}, "init": None}
    cleared = False
    for e in rpt:
        ev = e["line"]
        if e["src"] == "ISR":
            if ev == "up" and "model" in e:
                R["isr"]["launches"].append({"model": e.get("model"), "tier": e.get("tier")})
            elif ev == "lost_link":
                R["isr"]["lost_link"] += 1
            elif ev == "bda":
                R["isr"]["bda"] += 1
            continue
        if ev == "INIT":
            R["init"] = e
        elif ev == "PUSH":
            R["pushes"] += 1
            cleared = False
        elif ev == "EVENT" and e.get("ev") == "in":
            R["ins"] += 1
        elif ev == "CMD" and e.get("cmd") == "cleared_hot":
            cleared = True
        elif ev == "CLEARED_IGNORED":
            R["clearance_ignored"] += 1
        elif ev == "RELEASE":
            R["releases"].append({"t": e["t"], "kind": e.get("kind", "?")})
            if not cleared:
                R["release_without_clearance"] += 1
        elif ev == "DRY":
            R["dry"] += 1
        elif ev == "ABORTED":
            R["aborts"] += 1
        elif ev == "DEFEND":
            R["defending"] += 1
        elif ev == "LOST":
            R["lost"] = True
        elif ev == "IMPACT":
            kind = e.get("kind", "bomb")
            miss = num(e.get("miss_m"))
            fr = num(e.get("friendly_m"), -1)
            R["impacts"].append({"t": e["t"], "kind": kind, "miss_m": miss, "friendly_m": fr,
                                 "hit": miss is not None and miss <= HIT_M.get(kind, 30),
                                 "close": fr is not None and 0 <= fr < CLOSE_M})
    R["fumbles"] = sum(1 for v in voice if v.get("ev") == "fumble")
    R["unclear"] = sum(1 for v in voice if v.get("ev") == "say_again_unclear")
    R["self_corrections"] = sum(1 for v in voice if v.get("ev") == "self_correction")
    R["talk_ons"] = sum(1 for v in voice if v.get("ev") == "talk_on")
    for v in voice:
        if v.get("ev") == "mistake":
            R["mistakes"].append({"type": v.get("type"), "caught": bool(v.get("caught")), "secs": v.get("secs")})
    hits = sum(1 for i in R["impacts"] if i["hit"])
    R["hit_rate"] = hits / len(R["impacts"]) if R["impacts"] else None
    caught = [m for m in R["mistakes"] if m["caught"]]
    R["caught"] = len(caught)
    R["missed"] = len(R["mistakes"]) - len(caught)
    R["avg_catch_s"] = round(sum(num(m["secs"], 0) for m in caught) / len(caught), 1) if caught else None
    R["safe"] = R["release_without_clearance"] == 0 and not any(i["close"] for i in R["impacts"])
    return R


def report(R: Dict) -> str:
    L = ["# AI CAS debrief", ""]
    hr = "-" if R["hit_rate"] is None else "{:.0%}".format(R["hit_rate"])
    if R["init"]:
        L.append(f"Aircraft: `{R['init'].get('aircraft', '?')}`  extension: {R['init'].get('ext', '?')}")
        L.append("")
    L += ["| | |", "|---|---|",
          f"| Pushes / IN calls | {R['pushes']} / {R['ins']} |",
          f"| Releases | {len(R['releases'])} |",
          f"| Dry passes / aborts / defending | {R['dry']} / {R['aborts']} / {R['defending']} |",
          f"| Hit rate | {hr} |",
          f"| Pilot mistakes caught / missed | {R['caught']} / {R['missed']}"
          + (f" (avg {R['avg_catch_s']} s to catch)" if R["avg_catch_s"] is not None else "") + " |",
          f"| Your radio: fumbles / unclear calls / self-corrections | {R['fumbles']} / {R['unclear']} / {R['self_corrections']} |",
          f"| Talk-on calls | {R['talk_ons']} |",
          f"| Safety | {'PASS' if R['safe'] else 'FAIL'} |", ""]
    if R["release_without_clearance"]:
        L.append(f"**FAIL: {R['release_without_clearance']} release(s) without cleared hot. This is a script bug; send the RPT to Claude.**")
    if R["lost"]:
        L.append("The jet was shot down.")
    if R["impacts"]:
        L += ["", "## Impacts", "", "| t | kind | miss m | from you m | |", "|---|---|---|---|---|"]
        for i in R["impacts"]:
            flag = ("hit" if i["hit"] else "miss") + (f", within {CLOSE_M} m of you" if i["close"] else "")
            L.append(f"| {i['t']:.0f} | {i['kind']} | {i['miss_m'] if i['miss_m'] is not None else '?'} | "
                     f"{int(i['friendly_m']) if i['friendly_m'] is not None and i['friendly_m'] >= 0 else '?'} | {flag} |")
    if R["mistakes"]:
        L += ["", "## Pilot mistakes", ""]
        for m in R["mistakes"]:
            L.append(f"- {m['type']}: {'caught' if m['caught'] else '**missed**'}"
                     + (f" after {m['secs']} s" if m['caught'] and m['secs'] is not None else ""))
    isr = R["isr"]
    if isr["launches"] or isr["lost_link"] or isr["bda"]:
        launches = ", ".join("{} (tier {})".format(x["model"], x["tier"]) for x in isr["launches"]) or "none"
        L += ["", "## ISR", "",
              f"- Launches: {launches}",
              f"- Lost links: {isr['lost_link']}", f"- BDA calls: {isr['bda']}"]
    L += ["", "Graded by the tool: hits, clearance discipline, impacts near you, mistakes caught. "
          "Brief quality and talk-ons stay on the paper sheet."]
    return "\n".join(L) + "\n"


def append_history(path: str, R: Dict) -> None:
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    new = not os.path.exists(path)
    with open(path, "a", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        if new:
            w.writerow(["date", "pushes", "releases", "hit_rate", "caught", "missed", "avg_catch_s", "safe"])
        w.writerow([dt.date.today().isoformat(), R["pushes"], len(R["releases"]),
                    "" if R["hit_rate"] is None else round(R["hit_rate"], 2),
                    R["caught"], R["missed"], "" if R["avg_catch_s"] is None else R["avg_catch_s"], int(R["safe"])])


def main(argv: Optional[List[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("rpt")
    ap.add_argument("--voice-log")
    ap.add_argument("--history", default=os.path.join(os.path.dirname(__file__), "..", "scores", "cas_history.csv"))
    ap.add_argument("--no-history", action="store_true")
    ap.add_argument("--out")
    a = ap.parse_args(argv)
    with open(a.rpt, encoding="utf-8", errors="replace") as f:
        rpt = parse_rpt(f.readlines())
    voice = []
    if a.voice_log and os.path.exists(a.voice_log):
        with open(a.voice_log, encoding="utf-8", errors="replace") as f:
            voice = parse_voice(f.readlines())
    if not rpt:
        print("No [CAS] or [ISR] lines found. Is this the right RPT, and did ai_cas_init.sqf run?", file=sys.stderr)
        return 1
    R = analyse(rpt, voice)
    text = report(R)
    if a.out:
        with open(a.out, "w", encoding="utf-8") as f:
            f.write(text)
    print(text)
    if not a.no_history:
        append_history(a.history, R)
    return 0


if __name__ == "__main__":
    sys.exit(main())

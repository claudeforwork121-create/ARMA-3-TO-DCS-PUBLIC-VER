"""Sensor talk-on calls -> pod commands for arma/ai_cas (cas_cmd "sensor").

    "from your crosshairs, north three hundred"   slew_dir N 300
    "slew west two hundred meters"                slew_dir W 200
    "come toward me five hundred" / "away from me" slew_dir toward / away
    "slew to grid 123 456" / "look at TRP 3"      slew_to
    "look at my position" / "on me"               slew_to jtac
    "zoom in" / "zoom out" / "widen"              zoom
    "white hot" / "black hot" / "TV"              mode
    "what do you see" / "describe"                describe
    "that's your target" / "capture that"         capture
    "negative, not that one" / "wrong target"     reject

Input is normalized text (nineline.normalize). Standard library only.
"""
import re

import nineline as nl

VERB = r"(?:slew|look|move|shift|go|come|walk|bring|from (?:your|the) (?:crosshairs?|sensor(?: point)?|cross hairs?|pod|tgp|mark)|from there|then)"
DIST = r"(\d+(?:\.\d+)?) ?(meters|meter|m|k|klicks|kilometers)?"


def _dist(num, unit):
    d = float(num)
    if unit in ("k", "klicks", "kilometers"):
        d *= 1000
    return int(d)


def parse(n):
    """Normalized text -> sensor op dict, or None if this isn't a talk-on call."""
    if re.search(r"\b(that'?\s?s|that is|this is) (your|the|my) target\b|\bcapture( that| it| target)?\b|\block (it|that) up\b|\btarget captured\b", n):
        return {"op": "capture"}
    if re.search(r"\b(wrong (target|one|1|vehicle)|not that (?:one|1)|that'?\s?s not it|that is not it|negative,? not that)\b", n):
        return {"op": "reject"}
    if re.search(r"\bwhat do you see\b|\bdescribe\b|\bwhat are you looking at\b|\bsay what you see\b|\bcall (your )?contact\b|\bwhat'?\s?s in your (crosshairs|pod|sensor)\b", n):
        return {"op": "describe"}
    if re.search(r"\bzoom in\b|\bnarrow\b|\bincrease (zoom|magnification)\b", n):
        return {"op": "zoom", "dir": "in"}
    if re.search(r"\bzoom out\b|\bwiden\b|\bwide field\b|\bdecrease (zoom|magnification)\b", n):
        return {"op": "zoom", "dir": "out"}
    if re.search(r"\bwhite hot\b", n):
        return {"op": "mode", "mode": "whot"}
    if re.search(r"\bblack hot\b", n):
        return {"op": "mode", "mode": "bhot"}
    if re.search(r"\b(tv|day tv|cct?v|daylight|color)\b", n) and re.search(r"\b(go|switch|mode|to)\b", n):
        return {"op": "mode", "mode": "tv"}
    m = re.search(r"\b(?:toward|towards) (?:me|my position|friendlies)\b,? ?" + DIST, n) or \
        re.search(DIST + r",? (?:toward|towards) (?:me|my position|friendlies)\b", n)
    if m:
        return {"op": "slew_dir", "dir": "toward", "m": _dist(m.group(1), m.group(2))}
    m = re.search(r"\baway from me\b,? ?" + DIST, n) or re.search(DIST + r",? away from me\b", n)
    if m:
        return {"op": "slew_dir", "dir": "away", "m": _dist(m.group(1), m.group(2))}
    if re.search(r"\b" + VERB + r"\b", n) or re.search(r"\b(slew|look) (to|at)\b", n):
        if re.search(r"\b(my|our) (position|pos|strobe|mark)\b|\bon me\b", n):
            return {"op": "slew_to", "grid": {"jtac": "1"}}
        g = nl._grid(n)
        if g and "sensor" not in g:
            return {"op": "slew_to", "grid": g}
        m = re.search(r"\b" + nl.DIR_RE + r",? ?" + DIST, n)
        if m:
            return {"op": "slew_dir", "dir": nl._dir(m.group(1)), "m": _dist(m.group(2), m.group(3))}
        m = re.search(DIST + r",? (?:to the )?" + nl.DIR_RE, n)
        if m and m.group(1):
            return {"op": "slew_dir", "dir": nl._dir(m.group(3)), "m": _dist(m.group(1), m.group(2))}
    return None


ACK = {"slew_dir": "slewing.", "slew_to": "slewing.", "zoom": "copy.", "mode": "copy.",
       "describe": "stand by.", "capture": "capturing.", "reject": "copy, re-looking."}

HOW_TO = ("give me a direction and meters from my crosshairs, like north three hundred, "
          "or toward you two hundred")

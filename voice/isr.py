"""ISR drone operator for buddy nights (docs/design/ai-cas-pilot.md section 8).

Turns JTAC calls into isr_task messages for arma/ai_cas/ai_cas_isr.sqf and the drone's
isr_event replies into radio calls. Same strict style as the 9-line parser: an unclear
call gets "say again", never a guess.

    "Overlord, launch"                                  -> launch
    "Overlord, orbit grid 123 456, radius 1500, angels 5" -> orbit (radius m, altitude ft)
    "Overlord, orbit TRP 3" / "orbit my position"       -> orbit
    "slew to grid 456 789" / "slew TRP 2"               -> slew
    "track" / "track the truck"                         -> track (nearest enemy at the camera point)
    "sparkle" / "snake" / "stop"                        -> IR pointer (Shadow) or designation (MQ-9)
    "BDA" / "RTB"
"""
import re

import nineline as nl

FT = 0.3048


def parse(text):
    """JTAC text -> (task dict or None, reply text or None)."""
    n = nl.normalize(text)
    b = nl.brevity(n)
    task = None
    if re.search(r"\blaunch\b", n):
        task = {"cmd": "launch"}
    elif re.search(r"\borbit\b", n):
        task = {"cmd": "orbit"}
        task.update(_where(n))
        # "radius 1500", or just a distance: "orbit 500 meters", "orbit 1 k" (a height needs angels / feet)
        # (a grid's zone and square come out first: "37 M L M ..." is a grid, not 37 metres)
        bare = re.sub(r"\b\d{1,2} ?[a-z] ?[a-z] ?[a-z]\b", " ", n, flags=re.I)
        m = re.search(r"\bradius (\d+)( ?k| kilometers?)?\b", n) or \
            re.search(r"\b(\d+) ?(k|km|kilometers?|m|meters?|metres?)\b(?! ?(?:feet|ft|agl|altitude))", bare, re.I)
        if m:
            k = (m.group(2) or "").strip()
            task["radius"] = int(m.group(1)) * (1000 if k.startswith("k") else 1)
        m = re.search(r"\bangels (\d+)\b", n)
        if m:
            task["alt"] = round(int(m.group(1)) * 1000 * FT)
        m = re.search(r"\b(?:altitude|at) (\d{3,5}) ?(?:feet|ft)\b", n)
        if m:
            task["alt"] = round(int(m.group(1)) * FT)
    elif re.search(r"\bslew\b|\beyes on\b|\blook at\b", n):
        w = _where(n)
        if not w:
            return None, "say again the slew point."
        task = dict(cmd="slew", **w)
    elif re.search(r"\btrack\b", n):
        task = {"cmd": "track"}
    elif "snake" in b:
        task = {"cmd": "snake"}
    elif "sparkle" in b:
        task = {"cmd": "sparkle"}
    elif "stop" in b:
        task = {"cmd": "stop"}
    elif "bda" in b:
        task = {"cmd": "bda"}
    elif "rtb" in b:
        task = {"cmd": "rtb"}
    if task is None:
        return None, "say again."
    task = {"t": "isr_task", **task}
    return task, READBACK.get(task["cmd"], "copy.")


def _where(n):
    """Point for orbit/slew: same grid / TRP rules as line 6, or 'my position'."""
    if re.search(r"\b(my|our) (position|pos)\b|\bon me\b", n):
        return {"grid": {"jtac": "1"}}
    g = nl._grid(n)
    return {"grid": g} if g else {}


READBACK = {
    "launch": "launching.", "orbit": "moving to orbit.", "slew": "slewing.", "track": "looking.",
    "sparkle": "sparkle.", "snake": "snake.", "stop": "stop, laser off.", "bda": "stand by BDA.",
    "rtb": "RTB.",
}


def event_words(ev, data):
    """isr_event from Arma -> what the drone operator says."""
    d = data if isinstance(data, dict) else {}   # another script version's data must not raise
    if ev == "up":
        if d.get("already"):
            return "already up."
        if d.get("until"):
            return f"{d.get('model', 'drone')} up, {d.get('range_km', '?')} K range, on station until {d['until']}."
        return f"{d.get('model', 'drone')} up, {d.get('range_km', '?')} K range."
    if ev == "on_station":
        return "eyes on." if d.get("slew") else "on station."
    if ev == "tracking":
        return f"tracking {d.get('what', 'one')}."
    if ev == "no_track":
        return "negative, nothing moving there."
    if ev == "sparkle":
        if d.get("off"):
            return "laser off."
        return ("lasing." if d.get("designating") else "sparkle on.") + (" Snaking." if d.get("snake") else "")
    if ev == "bda":
        return (f"BDA: {d.get('vehicles_destroyed', 0)} vehicles destroyed, {d.get('dead', 0)} enemy down, "
                f"{d.get('enemy_moving', 0)} still moving.")
    if ev == "bingo":
        return "bingo battery, RTB."
    if ev == "lost_link":
        return f"lost link, {d.get('why', '')}, drone is going home."
    if ev == "rtb":
        return "RTB."
    if ev == "cant":
        return f"unable, {d.get('why', '')}."
    return None

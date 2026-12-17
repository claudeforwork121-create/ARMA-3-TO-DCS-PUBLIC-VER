"""Forgiving input and coaching for the AI CAS pilot.

Real JTACs fumble. Whisper mishears. This layer sits in front of the strict parser:

  clean(text)          drops fillers ("uh", "um"), stutters ("cleared cleared hot"),
                       and applies mid-call self-corrections:
                         "heading two seven zero, correction, two niner zero"  -> heading 290
                         "grid 123 456 I mean grid 123 457"                     -> grid 123457
  fuzzy(norm)          brevity words heard close but not exact ("clear hot", "a board",
                       "continued dry") -> [(word, score)]
  LINE_HELP / hint()   what to say next, in the pilot's voice, when you're stuck

Safety rule kept from the strict parser: a fuzzy "cleared hot" is never acted on. The
pilot asks "confirm cleared hot?" and waits for affirm / cleared hot. A fuzzy "abort" is
acted on at once (aborting by mistake is safe; failing to abort isn't).
Standard library only.
"""
import difflib
import re

FILLERS = {"uh", "uhh", "uhm", "um", "umm", "er", "erm", "ah", "ahh", "hmm", "eh", "like", "okay so",
           "so", "um,", "basically", "sorry"}
FILLER_PHRASES = ("you know", "i guess", "let me see", "hang on", "stand by", "wait one", "wait")
MARKERS = ("correction", "i mean", "scratch that", "disregard that", "make that", "no wait", "rather")
KEYWORDS = ("heading", "grid", "laser", "friendlies", "friendly", "egress", "ip", "bp", "trp",
            "final", "fah", "offset", "feet", "line")
NUMBERISH = set("zero oh one won two too three tree four fower five fife six seven eight nine niner "
                "ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty "
                "thirty forty fifty sixty seventy eighty ninety hundred thousand decimal point".split())

# canonical brevity phrase -> (name, minimum similarity)
FUZZY = [
    ("abort abort abort", "abort", 0.70),
    ("abort", "abort", 0.86),         # "about" scores 0.80 and must not abort
    ("cleared hot", "cleared_hot", 0.78),
    ("continue dry", "continue_dry", 0.80),
    ("readback correct", "readback_correct", 0.80),
    ("good readback", "readback_correct", 0.80),
    ("say again", "say_again", 0.82),
    ("return to base", "rtb", 0.82),
    ("re-attack", "reattack", 0.80),
    ("laser on", "laser_on", 0.82),
    ("affirm", "affirm", 0.80),
    ("affirmative", "affirm", 0.80),
    ("negative", "negative", 0.80),
]
# Whisper's usual mishearings, checked before the fuzzy ratio
KNOWN = {
    "clear hot": "cleared_hot", "cleared hop": "cleared_hot", "cleared hut": "cleared_hot",
    "clearing hot": "cleared_hot", "clear to hot": "cleared_hot", "cleared heart": "cleared_hot",
    "cleared hard": "cleared_hot", "clear it hot": "cleared_hot",
    "a board": "abort", "aboard": "abort", "a bort": "abort", "a bored": "abort", "abord": "abort",
    "continued dry": "continue_dry", "continue drive": "continue_dry", "continuing dry": "continue_dry",
    "read back correct": "readback_correct", "readback is correct": "readback_correct",
    "read back is correct": "readback_correct", "readback good": "readback_correct",
    "that's correct": "readback_correct", "that is correct": "readback_correct",
    "affirmative": "affirm", "affirm": "affirm", "yes": "affirm", "yep": "affirm", "correct": "affirm",
    "roger": "affirm", "negative": "negative", "no": "negative", "nope": "negative",
}


def _toks(text):
    return re.findall(r"[a-z0-9\-\.']+|,", text.lower())


def clean(text):
    """Raw transmission -> raw transmission without fillers, stutters and self-corrections."""
    t = text.lower()
    for ph in FILLER_PHRASES:
        t = re.sub(r"\b" + re.escape(ph) + r"\b", " ", t)
    toks = [w for w in _toks(t) if w not in FILLERS]
    # stutters: "cleared cleared hot" -> "cleared hot"; keep "abort abort abort" and digit runs
    out = []
    for w in toks:
        last = next((x for x in reversed(out) if x != ","), None)
        if last == w and w not in ("abort", ",") and w not in NUMBERISH and not w.isdigit():
            while out and out[-1] == ",":
                out.pop()
            continue
        out.append(w)
    toks = out
    # self-corrections (not "correction, line N", which the strict parser handles)
    for _ in range(4):
        idx = _marker(toks)
        if idx is None:
            break
        i, n = idx
        left = toks[:i]
        right = toks[i + n:]
        while left and left[-1] == ",":
            left.pop()
        while right and right[0] == ",":
            right.pop(0)
        if not right:
            toks = left
            break
        joiner = [","]
        if right[0] in KEYWORDS:
            kw = right[0]
            cut = max((j for j, w in enumerate(left) if w == kw), default=None)
            if cut is None and kw in ("friendlies", "friendly"):
                cut = max((j for j, w in enumerate(left) if w in ("friendlies", "friendly")), default=None)
            if cut is not None:
                left = left[:cut]
        else:
            while left and (left[-1] in NUMBERISH or re.fullmatch(r"[\d\.]+", left[-1])):
                left.pop()
            joiner = []          # "heading" + "two niner zero" stay one phrase
        toks = left + joiner + right
    s = " ".join(toks)
    s = re.sub(r"\s+,", ",", s)
    s = re.sub(r",(\s*,)+", ",", s)
    return s.strip(" ,")


def _marker(toks):
    for i in range(len(toks)):
        for m in MARKERS:
            mt = m.split()
            if toks[i:i + len(mt)] == mt:
                after = [w for w in toks[i + len(mt):] if w != ","]
                if m == "correction" and after[:1] == ["line"]:
                    continue
                return i, len(mt)
    return None


def fuzzy(norm):
    """Normalized text -> [(name, score)] for brevity words heard close to the real thing."""
    words = re.findall(r"[a-z\-']+", norm.lower())
    found = {}
    text = " ".join(words)
    for k, v in KNOWN.items():
        if re.search(r"(^|\s)" + re.escape(k) + r"(\s|$)", text):
            found[v] = max(found.get(v, 0), 0.95)
    for phrase, name, cut in FUZZY:
        n = len(phrase.split())
        for i in range(len(words) - n + 1):
            r = difflib.SequenceMatcher(None, " ".join(words[i:i + n]), phrase).ratio()
            if r >= cut:
                found[name] = max(found.get(name, 0), round(r, 2))
    return sorted(found.items(), key=lambda kv: -kv[1])


LINE_HELP = {
    1: "line 1 is the IP, like IP Alpha",
    2: "line 2 is the heading from the IP to the target, like heading two seven zero, then offset left or right if you want one",
    3: "line 3 is the distance from the IP in miles, like six point two",
    4: "line 4 is the target elevation, like two thousand one hundred feet",
    5: "line 5 is what the target is, like two trucks",
    6: "line 6 is where it is: a grid like grid one two three four five six, a TRP number, or talk-on",
    7: "line 7 is the mark: laser one six eight eight, smoke, IR, or no mark",
    8: "line 8 is where you are: friendlies, a direction and meters, like friendlies south eight hundred",
    9: "line 9 is the egress, like egress north",
}

STATE_HINT = {
    "HOLDING": "I'm ready for a nine-line. Start with nine-line follows, or give me a talk-on from my crosshairs.",
    "TALK_ON": "talk me on from my crosshairs: a direction and meters, like north three hundred. "
               "Say what do you see, and when I'm on it, say that's your target.",
    "AWAIT_CORRECT": "say readback correct, or correction, line, then the fix.",
    "INBOUND": "I'm inbound. Wait for my IN call, then cleared hot, continue dry, or abort.",
    "IN_CALLED": "I'm in. Say cleared hot, continue dry, or abort.",
    "CLEARED": "I'm cleared. Say abort if you need to stop me.",
    "OFF": "I'm off. Say re-attack, hold, BDA, or a new nine-line.",
    "DRY": "I'm off dry. Say re-attack or a new nine-line.",
    "RTB": "I'm heading home.",
    "OFF_STATION": "I'm not checked in yet.",
}


def hint(state):
    return STATE_HINT.get(state, "say again.")


LASER_HELP = ("laser codes are four digits, one, then one to seven, then one to eight twice, "
              "like one six eight eight")

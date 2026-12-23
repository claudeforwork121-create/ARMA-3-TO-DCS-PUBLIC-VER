"""Parse JTAC radio calls (text from Whisper) into structured CAS data.

Standard library only. Strict on purpose: a field it can't read comes back missing,
and the pilot brain asks "say again line N". It never guesses.

Formats follow the public JP 3-09.3 9-line. See "docs/design/ai-cas-pilot.md", section 4.
"""
import re

DIGIT_WORDS = {
    "zero": "0", "oh": "0", "one": "1", "won": "1", "two": "2", "to": None, "too": "2",
    "three": "3", "tree": "3", "four": "4", "fower": "4", "for": None, "five": "5", "fife": "5",
    "six": "6", "seven": "7", "eight": "8", "nine": "9", "niner": "9",
}
NATO = {
    "alpha": "A", "alfa": "A", "bravo": "B", "charlie": "C", "delta": "D", "echo": "E",
    "foxtrot": "F", "golf": "G", "hotel": "H", "india": "I", "juliet": "J", "juliett": "J",
    "kilo": "K", "lima": "L", "mike": "M", "november": "N", "oscar": "O", "papa": "P",
    "quebec": "Q", "romeo": "R", "sierra": "S", "tango": "T", "uniform": "U", "victor": "V",
    "whiskey": "W", "xray": "X", "x-ray": "X", "yankee": "Y", "zulu": "Z",
}
TENS = {"twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
        "eighty": 80, "ninety": 90}
SMALL = {"ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
         "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19}
DIRS = {
    "north": "N", "northeast": "NE", "north-east": "NE", "east": "E", "southeast": "SE",
    "south-east": "SE", "south": "S", "southwest": "SW", "south-west": "SW", "west": "W",
    "northwest": "NW", "north-west": "NW",
}
DIR_RE = r"(north-?east|north-?west|south-?east|south-?west|north|south|east|west|n|ne|e|se|s|sw|w|nw)\b"


def _dir(word):
    w = word.lower()
    if w in DIRS:
        return DIRS[w]
    return w.upper()


def normalize(text):
    """Lower-case, spoken digits -> digits, NATO words -> letters, merge digit runs.

    Commas and full stops are boundaries: digits are only merged inside one phrase,
    so "6.2, 2100 feet" stays two numbers. "decimal"/"point" between digits makes a decimal.
    """
    t = text.lower()
    # "nine-line", "9-line", "9 line", "nine line", "nine lines" (Whisper writes all of these).
    # The spaced form only before "follows" or a pause, and never right after a digit or a
    # decimal point, so "six point nine line four" stays a distance and a line number.
    t = re.sub(r"(?<![\d.])\b(?:nine|9)-lines?\b", "nineline", t)
    t = re.sub(r"(?<![\d.])(?<!point )\b(?:nine|9)\s*lines?\b(?=\s*(?:follows?\b|[,.;:!?]|$))", "nineline", t)
    t = t.replace("x-ray", "xray")
    # protect decimals written by Whisper ("6.2") from the full-stop boundary
    t = re.sub(r"(\d)\.(\d)", r"\1 decimal \2", t)
    t = re.sub(r"[;:!?]", ",", t)
    t = re.sub(r"\.(\s|$)", r",\1", t)
    phrases = t.split(",")
    out = []
    for ph in phrases:
        toks = re.findall(r"[a-z0-9\-]+", ph)
        conv = []
        i = 0
        while i < len(toks):
            w = toks[i]
            if w in TENS:
                v = TENS[w]
                if i + 1 < len(toks) and toks[i + 1] in DIGIT_WORDS and DIGIT_WORDS[toks[i + 1]] not in (None, "0"):
                    v += int(DIGIT_WORDS[toks[i + 1]]); i += 1
                conv.append(str(v))
            elif w in SMALL:
                conv.append(str(SMALL[w]))
            elif w in ("hundred",) and conv and conv[-1].isdigit():
                conv[-1] = str(int(conv[-1]) * 100)
            elif w in ("thousand",) and conv and conv[-1].isdigit():
                conv[-1] = str(int(conv[-1]) * 1000)
            elif w in DIGIT_WORDS and DIGIT_WORDS[w] is not None:
                conv.append(DIGIT_WORDS[w])
            elif w in NATO:
                conv.append(NATO[w])
            else:
                conv.append(w)
            i += 1
        # merge digit runs and decimals
        merged = []
        for w in conv:
            after_line = len(merged) >= 2 and merged[-2] in ("line", "trp")
            if merged and w.isdigit() and merged[-1].replace(".", "").isdigit() and "." not in merged[-1] \
                    and not (len(merged) >= 2 and merged[-2] == "decimal") and not after_line:
                merged[-1] += w
            elif merged and w.isdigit() and len(merged) >= 2 and merged[-1] == "decimal" and merged[-2].isdigit():
                merged.pop(); merged[-1] = merged[-1] + "." + w
            elif w in ("decimal", "point") and merged and merged[-1].isdigit():
                merged.append("decimal")
            else:
                merged.append(w)
        merged = ["." if w == "decimal" else w for w in merged]
        if merged:
            ph = " ".join(merged)
            # typed MGRS ("38t lm 4521 8833" after merging) -> "38 T L M 45218833"
            ph = re.sub(r"\b(\d{1,2}) ?([c-xC-X]) ?([a-zA-Z]) ?([a-zA-Z]) ?(\d{6}|\d{8}|\d{10})\b",
                        lambda m: f"{m.group(1)} {m.group(2).upper()} {m.group(3).upper()} {m.group(4).upper()} {m.group(5)}", ph)
            ph = re.sub(r"\bgrid ([a-zA-Z]) ?([a-zA-Z]) ?(\d{6}|\d{8}|\d{10})\b",
                        lambda m: f"grid {m.group(1).upper()} {m.group(2).upper()} {m.group(3)}", ph)
            out.append(ph)
    return " , ".join(out)


# ---------------------------------------------------------------- brevity

BREVITY = [
    ("abort", r"\babort\b"),
    ("cleared_hot", r"\bcleared hot\b"),
    ("continue_dry", r"\bcontinue dry\b"),
    ("say_again", r"\bsay again\b"),
    ("readback_correct", r"\b(read ?back correct|good read ?back|readback good)\b"),
    ("check_fire", r"\bcheck fire\b"),
    ("terminate", r"\bterminate\b"),
    ("hold", r"\b(hold|holding)\b(?! fire)"),
    ("push", r"\bpush\b"),
    ("rtb", r"\b(rtb|return to base)\b"),
    ("laser_on", r"\b(laser on|lasing)\b"),
    ("spot", r"\bspot\b"),
    ("sparkle", r"\bsparkle\b"),
    ("snake", r"\bsnake\b"),
    ("stop", r"\bstop\b"),
    ("contact", r"\bcontact\b"),
    ("continue", r"\bcontinue\b"),
    ("bda", r"\bbda\b|\bbattle damage\b"),
    ("reattack", r"\bre-?attack\b"),
]


def brevity(norm):
    """Return the list of brevity words present, most important first (abort wins)."""
    found = []
    for name, pat in BREVITY:
        if re.search(pat, norm):
            found.append(name)
    if "continue_dry" in found and "continue" in found:
        found.remove("continue")
    return found


# ---------------------------------------------------------------- 9-line

LINE_NAMES = {1: "IP", 2: "heading", 3: "distance", 4: "elevation", 5: "target description",
              6: "target location", 7: "mark", 8: "friendlies", 9: "egress"}
REQUIRED = (1, 2, 3, 4, 5, 6, 7, 8, 9)


def _grid(norm):
    # MGRS: optional zone (38 T), 100 km square (L M), 6/8/10 digits. Or digits only. Or TRP n.
    m = re.search(r"\btrp ([0-9]+|[a-zA-Z])\b", norm)
    if m:
        return {"trp": m.group(1).upper()}
    m = re.search(r"\b(?:(\d{1,2}) ?([C-X]) )?([A-Z]) ?([A-Z]) (\d{6}|\d{8}|\d{10})\b", norm)
    if m:
        g = {"digits": m.group(5), "square": m.group(3) + m.group(4)}
        if m.group(1):
            g["zone"] = m.group(1) + m.group(2)
        return g
    m = re.search(r"\bgrid (\d{6}|\d{8}|\d{10})\b", norm)
    if m:
        return {"digits": m.group(1)}
    # line 6 by sensor talk-on: the pilot's captured target
    if re.search(r"\b(talk ?-?on|talk on|sensor point|your sensor|your crosshairs|captured target|your capture)\b", norm):
        return {"sensor": "1"}
    return None


def grid_str(g):
    if not g:
        return "?"
    if "trp" in g:
        return "TRP " + g["trp"]
    if "sensor" in g:
        return "captured target" + (", grid " + say_grid(g["cap"]) if g.get("cap") else "")
    d = g["digits"]
    h = len(d) // 2
    parts = [g.get("zone", ""), g.get("square", ""), d[:h], d[h:]]
    return " ".join(p for p in parts if p)


def say_grid(d):
    h = len(d) // 2
    return d[:h] + " " + d[h:]


def laser_code_ok(code):
    """Laser codes: 4 digits, first 1, second 1-7, third and fourth 1-8 (1111-1788)."""
    s = str(code)
    return (len(s) == 4 and s[0] == "1" and s[1] in "1234567"
            and s[2] in "12345678" and s[3] in "12345678")


def ord_of(n):
    """The ordnance a JTAC asked for, from normalised text: "gun", "lgb", "bomb" or None."""
    if re.search(r"\b(?:guns?(?: run)?|strafe|strafing|30 m m|thirty mike mike|30 mm)\b", n, re.I) and not re.search(r"\bno guns?\b", n, re.I):
        return "gun"
    if re.search(r"\b(?:g ?b ?u[ -]?(?:12|10|54|38|49)|laser guided(?: bomb)?|l ?g ?b)\b", n, re.I):
        return "lgb"
    if re.search(r"\b(?:m(?:ar)?k[ -]?8[24]|unguided|dumb bombs?|general purpose|g ?p bombs?|slick)\b", n, re.I):
        return "bomb"
    return None


def parse_nineline(text):
    """Parse a full 9-line transmission. Returns (fields, missing_line_numbers, notes)."""
    n = normalize(text)
    f = {}
    notes = []
    # strip the header so call signs don't confuse the fields
    body = re.split(r"\bnineline(?: follows)?\b", n, maxsplit=1)
    body = body[1] if len(body) > 1 else n

    # line-numbered style: "line 1 IP alpha, line 2 ..."
    numbered = {}
    for m in re.finditer(r"\bline (\d) (.*?)(?=\bline \d\b|\bremarks\b|$)", body):
        numbered[int(m.group(1))] = m.group(2).strip(" ,")

    def seg(k):
        return numbered.get(k, body)

    m = re.search(r"\b(ip|bp)\b ([a-z0-9]+(?: [a-z0-9]+)?)", seg(1), re.I)
    if m:
        name = m.group(2).split(" ,")[0].strip()
        name = name.split()[0] if not numbered.get(1) else name
        f["ip"] = {"type": m.group(1).upper(), "name": name.upper()}
    m = re.search(r"\bheading (\d{1,3})\b", seg(2))
    if m and int(m.group(1)) <= 360:
        f["hdg"] = int(m.group(1)) % 360
        mo = re.search(r"\boffset (left|right)\b", seg(2))
        if mo:
            f["offset"] = mo.group(1)
    # distance: first number after heading/offset (or line 3), before "feet"
    if 3 in numbered:
        m = re.search(r"(\d+(?:\.\d+)?)", numbered[3])
    else:
        m = re.search(r"\bheading \d{1,3}(?: , | )(?:offset (?:left|right)(?: , | ))?(\d+(?:\.\d+)?)\b(?! feet)", body)
    if m:
        f["dist_nm"] = float(m.group(1))
    m = re.search(r"(\d{1,5}) (?:feet|ft)\b(?: msl)?", seg(4))
    if m:
        f["elev_ft"] = int(m.group(1))
    # description: after elevation up to the grid
    if 5 in numbered:
        f["tgt"] = numbered[5]
    else:
        m = re.search(r"\d{1,5} (?:feet|ft)(?: msl)? , (.*?) , (?:grid|trp|location|talk|sensor|your crosshairs|captured|\d{1,2} ?[c-x] )", body, re.I)
        if m and m.group(1).strip():
            f["tgt"] = m.group(1).strip()
    g = _grid(seg(6) if 6 in numbered else body)
    if g:
        f["grid"] = g
    s7 = seg(7)
    m = re.search(r"\blaser (\d{4})\b", s7)
    if m:
        code = int(m.group(1))
        f["mark"] = {"type": "laser", "code": code}
        if not laser_code_ok(code):
            notes.append("laser_code_invalid")
    elif re.search(r"\bno mark\b", s7):
        f["mark"] = {"type": "none"}
    elif re.search(r"\b(smoke|willie pete|wp|white phos)", s7):
        f["mark"] = {"type": "smoke"}
    elif re.search(r"\b(ir|infrared|pointer)\b", s7):
        f["mark"] = {"type": "ir"}
    m = re.search(r"\bfriendl(?:ies|y) " + DIR_RE + r" (?:, )?(\d+(?:\.\d+)?) ?(meters|m|klicks|k|kilometers)?", seg(8))
    if m:
        dist = float(m.group(2))
        if m.group(3) in ("klicks", "k", "kilometers"):
            dist *= 1000
        f["friendlies"] = {"dir": _dir(m.group(1)), "m": int(dist)}
    m = re.search(r"\begress (?:to (?:the )?)?(?:" + DIR_RE + r"|(ip|bp) ([a-z0-9]+))", seg(9))
    if m:
        f["egress"] = _dir(m.group(1)) if m.group(1) else (m.group(2).upper() + " " + m.group(3).upper())

    # remarks and restrictions
    r = {}
    m = re.search(r"\b(?:final attack heading|fah)s? (\d{1,3}) (?:to|through|thru|-) (\d{1,3})", n)
    if m:
        r["fah"] = [int(m.group(1)) % 360, int(m.group(2)) % 360]
    m = re.search(r"\b(?:laser to target line|ltl) (\d{1,3})", n)
    if m:
        r["ltl"] = int(m.group(1)) % 360
    if re.search(r"\bdanger close\b", n):
        r["danger_close"] = True
    m = re.search(r"\b(?:time on target|tot) (\d{2,4})", n)
    if m:
        r["tot"] = m.group(1)
    m = re.search(r"\b(?:time to target|ttt) (\d{1,2})(?: minutes| min)?", n)
    if m:
        r["ttt_min"] = int(m.group(1))
    if r:
        f["restr"] = r

    # ordnance, usually in the remarks: Arma's attack reads "ord" (lgb, bomb, gun); without it the
    # pilot drops an LGB on a laser mark and a plain bomb otherwise
    o = ord_of(n)
    if o:
        f["ord"] = o

    have = {1: "ip", 2: "hdg", 3: "dist_nm", 4: "elev_ft", 5: "tgt", 6: "grid", 7: "mark",
            8: "friendlies", 9: "egress"}
    missing = [k for k in REQUIRED if have[k] not in f]
    return f, missing, notes


def parse_correction(text):
    """'correction, line 6 grid ...' -> (line_number, partial fields) or None.

    Works on the raw text after "line N" so the rest goes through normalize() once.
    """
    raw = text.lower()
    if "correction" not in raw:
        return None
    m = re.search(r"\bline[ ,]+([0-9]|one|two|three|tree|four|fower|five|fife|six|seven|eight|nine|niner)\b", raw)
    if not m:
        return None
    line = int(normalize(m.group(1)).strip())
    rest = text[m.end():].strip(" ,.")
    if line == 3:
        mm = re.search(r"(\d+(?:\.\d+)?)", normalize(rest))
        return (3, {"dist_nm": float(mm.group(1))}) if mm else (3, {})
    if line == 5:
        return (5, {"tgt": normalize(rest).strip(" ,")})
    prefix = {1: "IP ", 2: "heading ", 4: "", 6: "grid ", 7: "", 8: "friendlies ", 9: "egress "}[line]
    rn = normalize(rest)
    if line == 1 and re.match(r"(ip|bp)\b", rn):
        prefix = ""
    if line == 2 and rn.startswith("heading"):
        prefix = ""
    if line == 6 and (rn.startswith("grid") or rn.startswith("trp")):
        prefix = ""
    if line == 8 and rn.startswith("friendl"):
        prefix = ""
    if line == 9 and rn.startswith("egress"):
        prefix = ""
    probe = prefix + rest
    if line == 4 and not re.search(r"feet|ft", rn):
        probe += " feet"
    f, _, _ = parse_nineline("nine-line follows, " + probe)
    key = {1: "ip", 2: "hdg", 4: "elev_ft", 6: "grid", 7: "mark", 8: "friendlies", 9: "egress"}[line]
    out = {key: f[key]} if key in f else {}
    if line == 2 and "offset" in f:
        out["offset"] = f["offset"]
    return (line, out)

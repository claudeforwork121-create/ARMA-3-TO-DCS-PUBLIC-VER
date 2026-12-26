"""What the AI pilot says, worded like a real pilot on the radio.

pick(key, stress, rng, swearing, **fields): one of several phrasings, chosen by stress
  (calm < 0.35 <= tense < 0.7 <= panic). With swearing off, lines with swearing are skipped.
humanize(text, stress, rng): adds the odd "uh" and, now and then, a spoken self-correction of a number.
speakable(text): turns digits, units and abbreviations into how a pilot says them
  ("laser 1688" -> "laser one six eight eight", "2100 feet" -> "two thousand one hundred feet").
Standard library only.
"""
import re

SWEAR = re.compile(r"\b(fuck\w*|shit\w*|goddamn\w*|damn\w*|jesus|christ|hell)\b", re.I)

L = {
    "pushing": {
        "calm": ["{cs}, pushing.", "{cs}, push.", "{cs}, pushing from the IP."],
    },
    "in": {
        "calm": ["{cs}, in from the {dir}.", "{cs}, in, {dir}.", "{cs}, in from the {dir}, wings level."],
        "tense": ["{cs}, in from the {dir}.", "{cs}, in, {dir}."],
    },
    "ten_seconds": {
        "calm": ["{cs}, ten seconds.", "Ten seconds.", "{cs}, ten seconds out."],
    },
    "spot": {
        "calm": ["{cs}, spot.", "Spot.", "{cs}, spot, good spot."],
    },
    "no_spot": {
        "calm": ["{cs}, no spot.", "{cs}, negative spot."],
        "tense": ["{cs}, no spot, no spot.", "{cs}, no spot! Check your laser."],
    },
    "cleared_hot": {
        "calm": ["{cs}, cleared hot.", "Cleared hot, {cs}."],
    },
    "aborting": {
        "calm": ["{cs}, aborting.", "{cs}, abort, copy."],
        "tense": ["{cs}, aborting, aborting.", "Abort, {cs}."],
    },
    "off": {
        "calm": ["{cs}, off {dir}.", "{cs}, off, {dir}.", "Off {dir}, {cs}."],
        "tense": ["{cs}, off {dir}.", "Off {dir}."],
    },
    "winchester": {
        "calm": ["{cs}, Winchester {kind}, still have {left}.", "{cs}, that's my last of the {kind}. Still got {left}."],
        "tense": ["{cs}, Winchester {kind}! Still have {left}."],
    },
    "winchester_sub": {
        "calm": ["{cs}, Winchester {kind}. I'll bring {sub} instead.", "{cs}, out of {kind}, coming in with {sub}."],
        "tense": ["{cs}, no more {kind}! Bringing {sub}."],
    },
    "winchester_all": {
        "calm": ["{cs}, Winchester. RTB to rearm, back in {mins} minutes.", "{cs}, I'm Winchester, heading home to rearm. Back in about {mins}."],
        "tense": ["{cs}, Winchester, Winchester. RTB to rearm, back in {mins}."],
    },
    "rearmed": {
        "calm": ["{cs}, back on station with {left}, until {until}. Ready for tasking.", "{cs}, rearmed and back, {left}, until {until}."],
    },
    "bingo": {
        "calm": ["{cs}, bingo, RTB.", "{cs}, that's bingo, heading home.", "{cs}, bingo fuel, RTB."],
        "tense": ["{cs}, bingo, bingo. RTB.", "{cs}, I'm bingo, I gotta go."],
    },
    "defending": {
        "panic": [
            "{cs}, defending! Missile launch, {bear}! Defending, defending!",
            "Shit! {cs}, defending! Missile launch, {bear}!",
            "Oh shit! {cs}, defending! Missile in the air, {bear}!",
            "Fuck! Missile launch, {bear}! {cs}, defending!",
            "{cs}, defending! Flares, flares! Breaking {side}!",
            "Fuck, fuck! {cs}, defending! Flares! Come on, come on!",
            "{cs}, defending, defending! Missile, {bear}! Flares!",
        ],
    },
    "lost": {
        "panic": [
            "{cs}, I'm hit, I'm hit! Ejecting! Ejecting!",
            "Shit! {cs} is going down! Ejecting!",
            "Fuck! {cs}, I'm hit! Ejecting, ejecting!",
            "{cs}, mayday, mayday! I'm hit, ejecting!",
        ],
    },
    "hit": {
        "panic": [
            "{cs}, I'm hit! I'm hit!",
            "Shit! {cs}, taking hits! I'm hit!",
            "Fuck! {cs}, I'm hit, {engine} engine!",
            "{cs}, I'm hit, {engine} engine fire!",
        ],
    },
    "taking_fire": {
        "tense": [
            "{cs}, taking fire from {where}.",
            "{cs}, I'm taking fire from {where}.",
            "{cs}, taking fire.",
        ],
        "panic": [
            "{cs}, taking fire! From {where}!",
            "Shit! {cs}, taking fire from {where}!",
            "{cs}, I'm getting shot at! {where}!",
            "Triple-A! {cs}, taking fire from {where}!",
            "{cs}, taking fire, taking fire!",
            "Shit! {cs}, I'm getting shot at!",
        ],
    },
    "defend_over": {
        "tense": [
            "{cs}, uh, clean. Missile's gone.",
            "{cs}, clean. Holy shit.",
            "{cs}, clean. Jesus, that was close.",
            "{cs}, I'm clean, missile's defeated.",
            "{cs}, clean. Coming back around.",
        ],
    },
    "defend_damaged": {
        "tense": [
            "{cs}, missile's gone, but I'm damaged. Checking systems, stand by.",
            "{cs}, clean, but I took some damage. Stand by.",
        ],
    },
    "relief": {
        "calm": [
            "{cs}, back in the holding pattern. That was a little sporty.",
            "{cs}, holding. Heart rate's coming back down.",
            "{cs}, back on station. Gonna need new underwear after that one.",
            "{cs}, holding. Not doing that again if I can help it.",
            "{cs}, back on station. Okay. Okay. Ready for tasking.",
        ],
    },
    "busy": {
        "panic": ["Stand by!", "Wait one!", "{cs}, stand by, busy!", "Not now! Stand by!"],
    },
    "smoke": {
        "calm": ["{cs}, contact your smoke.", "{cs}, I've got your {color} smoke.", "{cs}, contact {color} smoke."],
        "tense": ["{cs}, contact smoke.", "{cs}, got your smoke."],
    },
    "low_alt": {
        "tense": ["{cs}, pulling off, that was low.", "Whoa. {cs}, off, little low on that one."],
    },
}


def band_of(s):
    return "panic" if s >= 0.7 else "tense" if s >= 0.35 else "calm"


def pick(key, stress, rng, swearing=True, **fields):
    """a phrasing for key at this stress level, or None if there is no such key"""
    if key not in L:
        return None
    opts = L[key]
    order = {"panic": ["panic", "tense", "calm"], "tense": ["tense", "calm", "panic"],
             "calm": ["calm", "tense", "panic"]}[band_of(stress)]
    for b in order:
        cand = opts.get(b, [])
        if not swearing:
            cand = [c for c in cand if not SWEAR.search(c)]
        # prefer phrasings whose details we actually have (no "taking fire from ..." without a where)
        have = [c for c in cand if all(fields.get(f) not in (None, "") for f in re.findall(r"\{(\w+)\}", c))]
        cand = have or cand
        if cand:
            return fill(rng.choice(cand), fields)
    return None


def fill(t, fields):
    out = t
    for k, v in fields.items():
        out = out.replace("{" + k + "}", str(v) if v not in (None, "") else "")
    out = re.sub(r"\{\w+\}", "", out)
    # tidy up after empty fields: "launch, !" -> "launch!", "fire,  ." -> "fire."
    out = re.sub(r"\s*,\s*([!.?])", r"\1", out)
    out = re.sub(r"([!.?])(\s*[!.?])+", r"\1", out)
    out = re.sub(r",\s*,", ",", out)
    out = re.sub(r"\s{2,}", " ", out).strip()
    out = re.sub(r"(^|[.!?]\s+)([!.?]+\s*)", r"\1", out)
    out = re.sub(r"(^|[.!?]\s+)([a-z])", lambda m: m.group(1) + m.group(2).upper(), out)
    return out


# ------------------------------------------------------------------ how numbers are said
ONES = "zero one two three four five six seven eight nine".split()
TEENS = "ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
TENS = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()
ABBR = {
    r"\bGBU-(\d+)": lambda m: "G-B-U " + words(int(m.group(1))),
    r"\bA-10C?\b": lambda m: "A ten",
    r"\bRTB\b": lambda m: "R-T-B",
    r"\bBDA\b": lambda m: "B-D-A",
    r"\bTRP\b": lambda m: "T-R-P",
    r"\bIP\b": lambda m: "I-P",
    r"\bIR\b": lambda m: "I-R",
    r"\bMGRS\b": lambda m: "M-G-R-S",
}


def words(n):
    """natural English number words, 0-9999"""
    if n < 10:
        return ONES[n]
    if n < 20:
        return TEENS[n - 10]
    if n < 100:
        return TENS[n // 10] + ("" if n % 10 == 0 else " " + ONES[n % 10])
    if n < 1000:
        return ONES[n // 100] + " hundred" + ("" if n % 100 == 0 else " " + words(n % 100))
    return words(n // 1000) + " thousand" + ("" if n % 1000 == 0 else " " + words(n % 1000))


def digits(s):
    return " ".join(ONES[int(c)] for c in s)


PHON = dict(zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ",
                "Alpha Bravo Charlie Delta Echo Foxtrot Golf Hotel India Juliett Kilo Lima Mike November "
                "Oscar Papa Quebec Romeo Sierra Tango Uniform Victor Whiskey X-ray Yankee Zulu".split()))


def mil_time(hhmm):
    """military time the way it's said: 1530 fifteen thirty, 1500 fifteen hundred, 0905 zero nine oh five"""
    hh, mm = int(hhmm[:2]), int(hhmm[2:])
    h = ("zero " + ONES[hh]) if hh < 10 else words(hh)
    if hh == 0:
        h = "zero zero"
    if mm == 0:
        return h + " hundred"
    return h + " " + (("oh " + ONES[mm]) if mm < 10 else words(mm))


def speakable(text):
    t = text
    t = re.sub(r"\buntil (\d{4})\b", lambda m: "until " + mil_time(m.group(1)), t)
    # MGRS zone and square: "38T LM" -> "three eight Tango, Lima Mike"
    t = re.sub(r"\b(\d{1,2})([C-X])\s+([A-Z])([A-Z])\b",
               lambda m: digits(m.group(1)) + " " + PHON[m.group(2)] + ", " + PHON[m.group(3)] + " " + PHON[m.group(4)], t)
    t = re.sub(r"\b(\d{1,2})([C-X])\b", lambda m: digits(m.group(1)) + " " + PHON[m.group(2)], t)
    # spelled letters are said in the military alphabet: "TRP C" -> "TRP Charlie", "grid LM" -> "grid Lima Mike"
    t = re.sub(r"\b(IP|BP|TRP|CP|point|checkpoint|target|objective)\s+([A-Z])\b(?![-\w])",
               lambda m: m.group(1) + " " + PHON[m.group(2)], t)
    t = re.sub(r"\bgrid ([A-Z])([A-Z])\b", lambda m: "grid " + PHON[m.group(1)] + " " + PHON[m.group(2)], t)
    # headings are always digit by digit, including "240 to 300"
    t = re.sub(r"\b(heading|headings|bearing)\s+(\d{3})(\s+to\s+)?(\d{3})?",
               lambda m: m.group(1) + " " + digits(m.group(2)) + ((m.group(3) or "") + digits(m.group(4)) if m.group(4) else ""), t)
    for pat, fn in ABBR.items():
        t = re.sub(pat, fn, t)
    t = re.sub(r"\bHog (\d+)", lambda m: "Hog " + digits(m.group(1)), t)
    t = re.sub(r"(\d+)\.(\d+)", lambda m: digits(m.group(1)) + " point " + digits(m.group(2)), t)

    def num(m):
        s, unit = m.group(1), (m.group(2) or "")
        n = int(s)
        u = unit.strip().lower()
        if u.startswith(("millimeter", "minute", "second", "percent", "mile")) and n < 1000:
            return words(n) + unit
        if (u.startswith(("feet", "foot", "meter")) or (len(s) >= 3 and n % 100 == 0)) and n <= 99000 and not s.startswith("0"):
            if n % 100 == 0 or u.startswith(("feet", "foot")):
                return (words(n) if n < 10000 else words(n // 1000) + " thousand"
                        + ("" if n % 1000 == 0 else " " + words(n % 1000))) + unit
        return digits(s) + unit
    t = re.sub(r"\b(\d+)(\s+(?:millimeters?|minutes?|seconds?|percent|miles?|feet|foot|meters?)\b)?", num, t)
    return t


DIGIT_RUN = re.compile(r"\b((?:zero|one|two|three|four|five|six|seven|eight|nine)(?: (?:zero|one|two|three|four|five|six|seven|eight|nine)){2,})\b")


def humanize(text, stress, rng):
    """the odd 'uh' and a spoken self-correction now and then (calm/tense only); text must be speakable()"""
    if stress >= 0.7:
        return text
    t = text
    runs = list(DIGIT_RUN.finditer(t))
    if runs and rng.random() < 0.07:
        m = rng.choice(runs)
        ws = m.group(1).split()
        i = rng.randrange(len(ws))
        wrong = list(ws)
        wrong[i] = ONES[(ONES.index(ws[i]) + rng.choice([1, 9])) % 10]
        said = " ".join(wrong[: i + 1])
        t = t[: m.start()] + said + "... correction, " + m.group(1) + t[m.end():]
    elif len(t.split()) >= 8 and rng.random() < 0.18:
        parts = t.split(", ", 1)
        if len(parts) == 2:
            t = parts[0] + ", uh, " + parts[1]
    return t

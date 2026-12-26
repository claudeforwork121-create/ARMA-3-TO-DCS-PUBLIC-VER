"""Pilot brain for the AI CAS pilot: state machine plus mistake model.

Input: JTAC transmissions (text) and events from Arma ("ten_seconds", "in", "spot",
"no_spot", "release", "off", "impact", "defending", "bingo", "unable", "sensor", "captured",
"winchester", "rearmed").

Forgiving: fillers, stutters and mid-call self-corrections are cleaned (coach.py); a
9-line can come in pieces; misheard brevity is matched fuzzily, except that a fuzzy
"cleared hot" is confirmed before it counts. With coaching on, "say again" comes with
what to say next. Talk-on calls (talkon.py) drive the pilot's targeting pod.
Output: a list of actions:
  ("say", text)        -> Piper speaks it as the pilot
  ("send", message)    -> JSON to Arma through the bridge (design section 9)
  ("log", record)      -> [CAS] line for score.py

Design: "docs/design/ai-cas-pilot.md", sections 5 and 6. Standard library only.
"""
import random
import re
import time

import coach as co
import lines as ln
import nineline as nl
import stress as st
import talkon as tk

STATUS = {"HOLDING": "holding, ready for tasking", "OFF_STATION": "checking in", "AWAIT_CORRECT": "waiting on your readback",
          "INBOUND": "inbound to the IP", "IN_CALLED": "in, ready for clearance", "CLEARED": "in hot",
          "OFF": "off, coming back to the hold", "DRY": "off dry, holding", "RTB": "R-T-B", "TALK_ON": "ready for talk-on"}


STORE_WORDS = {"lgb": "GBUs", "bomb": "Mark 82s", "gun": "guns"}


def _and(items):
    items = [i for i in items if i]
    return items[0] if len(items) == 1 else (", ".join(items[:-1]) + " and " + items[-1] if items else "")

DIR_WORDS = {"N": "north", "NE": "northeast", "E": "east", "SE": "southeast", "S": "south",
             "SW": "southwest", "W": "west", "NW": "northwest"}

# chance per opportunity that the pilot makes a mistake, by mistake level 0-3
MISTAKE_P = {0: 0.0, 1: 0.15, 2: 0.35, 3: 0.6}

READBACK_MISTAKES = ("grid_digit", "friendlies", "fah_missed", "laser_code")
RUN_MISTAKES = ("late_in", "wrong_in_heading")

CLEARANCE_WINDOW_S = 20.0   # after the IN call, time to clear hot before going dry
LATE_IN_DELAY_S = 8.0


def compass(hdg):
    """Direction the aircraft comes IN from, given its run-in heading."""
    frm = (hdg + 180) % 360
    names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
    return names[int((frm + 22.5) // 45) % 8]


def in_fah(hdg, fah):
    lo, hi = fah
    if lo <= hi:
        return lo <= hdg <= hi
    return hdg >= lo or hdg <= hi


DIR_BEARING = {"N": 0, "NE": 45, "E": 90, "SE": 135, "S": 180, "SW": 225, "W": 270, "NW": 315}
LASER_GEOMETRY_DEG = 45   # game house rule: run-in within this of the target->friendlies line is flagged


def hdg_diff(a, b):
    return abs((a - b + 180) % 360 - 180)


def laser_geometry_fix(task):
    """If a laser-marked run heads over the target toward the friendly lasing team, return a
    safer run-in heading (90 deg off that line, nearest the requested one); else None."""
    if task.get("mark", {}).get("type") != "laser" or "hdg" not in task:
        return None
    b = DIR_BEARING.get(str(task.get("friendlies", {}).get("dir", "")).upper())
    if b is None or hdg_diff(task["hdg"], b) > LASER_GEOMETRY_DEG:
        return None
    a, c = (b + 90) % 360, (b - 90) % 360
    return a if hdg_diff(task["hdg"], a) <= hdg_diff(task["hdg"], c) else c


def say_digits(d):
    h = len(d) // 2
    return d[:h] + " " + d[h:]


def _num(v, default):
    """A number from an Arma event field; anything that isn't one gives the default."""
    try:
        f = float(v)
        return f if f == f else default
    except (TypeError, ValueError):
        return default


class Pilot:
    def __init__(self, callsign="Hog 11", jtac="Anvil", mistake_level=1, seed=None, clock=time.monotonic,
                 coaching=1, variety=False, swearing=True):
        # variety: varied, stress-dependent phrasing (lines.py), missed calls under stress, the come-down.
        # Off by default so the plain wording stays fixed (tests); the live service turns it on.
        self.variety = variety
        self.swearing = swearing
        self.vrng = random.Random(None if seed is None else seed + 1)
        self.stress = st.Stress(clock)
        self.betty_q = []           # voice warnings for the next transmission ("Bitchin' Betty")
        self.defending_until = 0.0
        self.close_call = False     # a missile defense happened; a dry remark once he calms down
        self.sig = 1.0              # radio signal quality from Arma (distance, terrain)
        self.last_fire = -999.0
        self.smoke_called = False
        self.coaching = coaching    # 0 off, 1 hints after a fumble (default), 2 hints every time
        self.fumbles = 0            # consecutive transmissions the pilot couldn't use
        self.confirm = None         # (what, expiry) for a fuzzy clearance waiting on "affirm"
        self.partial = None         # 9-line fields so far, when it came in pieces
        self.capture = None         # last captured target from the pod {"grid": ..., "desc": ...}
        self.capture_mistake = None
        self.checked_in = False
        self.cs = callsign
        self.jtac = jtac
        self.level = mistake_level
        self.rng = random.Random(seed)
        self.clock = clock
        self.state = "OFF_STATION"
        self.task = None          # what the JTAC actually passed (after corrections)
        self.flown = None         # what the pilot will fly (may carry an uncaught mistake)
        self.mistake = None       # active mistake dict
        self.mistakes = []        # all mistakes this sortie, for scoring
        self.in_time = None
        self.pending_in = None
        self.run_mistake = None
        self.runs = 0

    # ------------------------------------------------------------ helpers
    def stress_level(self):
        """current stress 0..1"""
        self.stress.set_phase(self.state)
        return self.stress.level()

    def voice_ctx(self):
        """for the voice renderer: what's going on in the cockpit during the next call"""
        b, self.betty_q = self.betty_q, []
        return {"defending": self.clock() < self.defending_until, "betty": b, "sig": self.sig}

    def _s(self, key, default, **f):
        """("say", ...) with a varied phrasing when variety is on, else the fixed default"""
        if self.variety:
            t = ln.pick(key, self.stress_level(), self.vrng, self.swearing, cs=self.cs, **f)
            if t:
                return ("say", t)
        return ("say", default)

    def _roll(self):
        return self.rng.random() < MISTAKE_P.get(self.level, 0.0)

    def _log(self, ev, **kw):
        rec = {"ev": ev, "t": round(self.clock(), 1)}
        rec.update(kw)
        return ("log", rec)

    def _new_mistake(self, kind, line=None):
        m = {"type": kind, "line": line, "t0": self.clock(), "caught": None}
        self.mistakes.append(m)
        return m

    def _close_mistake(self, caught):
        acts = []
        if self.mistake and self.mistake["caught"] is None:
            self.mistake["caught"] = caught
            dt = round(self.clock() - self.mistake["t0"], 1)
            acts.append(self._log("mistake", type=self.mistake["type"], caught=caught, secs=dt))
        self.mistake = None
        return acts

    # ------------------------------------------------------------ outputs
    def start(self, until=None):
        """Pilot checks in. until: Arma clock time (military, "1530") he has to leave by, if known."""
        self.state = "HOLDING"
        self.checked_in = True
        stay = f"on station until {until}, " if until else ""
        return [("say", f"{self.jtac}, {self.cs}, checking in, one A-10, "
                        "two GBU-12, two Mavericks, 30 millimeter, laser and IR capable, "
                        f"{stay}ready for tasking.")]

    def _readback(self):
        f = dict(self.task)
        self.flown = {k: (dict(v) if isinstance(v, dict) else v) for k, v in f.items()}
        self.mistake = None
        if self._roll():
            options = ["grid_digit", "friendlies"]
            if "restr" in f and "fah" in f["restr"]:
                options.append("fah_missed")
            if f["mark"].get("type") == "laser":
                options.append("laser_code")
            kind = self.rng.choice(options)
            line = {"grid_digit": 6, "friendlies": 8, "fah_missed": "restr", "laser_code": 7}[kind]
            self.mistake = self._new_mistake(kind, line)
            if kind == "grid_digit" and "digits" in self.flown["grid"]:
                d = list(self.flown["grid"]["digits"])
                i = self.rng.randrange(len(d))
                d[i] = str((int(d[i]) + self.rng.choice([1, 2, 7, 8])) % 10)
                self.flown["grid"] = dict(self.flown["grid"], digits="".join(d))
            elif kind == "grid_digit":
                self.mistake["type"] = kind = "friendlies"
                self.mistake["line"] = 8
            if kind == "friendlies":
                fr = dict(self.flown["friendlies"])
                fr["m"] = max(100, fr["m"] + self.rng.choice([-400, -200, 200, 400]))
                self.flown["friendlies"] = fr
            elif kind == "fah_missed":
                r = dict(self.flown["restr"]); r.pop("fah"); self.flown["restr"] = r
            elif kind == "laser_code":
                code = self.flown["mark"]["code"]
                alt = [c for c in (1688, 1511, 1588, 1686, 1788) if c != code]
                self.flown["mark"] = dict(self.flown["mark"], code=self.rng.choice(alt))
        parts = [f"{self.flown['elev_ft']} feet"]
        g = self.flown["grid"]
        if "trp" in g:
            parts.append(f"TRP {g['trp']}")
        elif "sensor" in g:
            parts.append(nl.grid_str(g))
        else:
            parts.append("grid " + " ".join(p for p in (g.get("zone"), g.get("square")) if p) +
                         " " + say_digits(g["digits"]))
        if self.flown["mark"].get("type") == "laser":
            parts.append(f"laser {self.flown['mark']['code']}")
        fr = self.flown["friendlies"]
        parts.append(f"friendlies {DIR_WORDS.get(fr['dir'], fr['dir'])} {fr['m']}")
        r = self.flown.get("restr", {})
        if "fah" in r:
            parts.append(f"final attack heading {r['fah'][0]:03d} to {r['fah'][1]:03d}")
        if r.get("danger_close"):
            parts.append("danger close")
        self.state = "AWAIT_CORRECT"
        say = f"{self.cs}, " + ", ".join(parts) + "."
        acts = []
        fix = laser_geometry_fix(self.flown)
        if fix is not None:
            say += (f" Be advised, heading {self.flown['hdg']:03d} has me running at your laser team."
                    f" Request run-in heading {fix:03d}.")
            if self.coaching:
                say += " Keep my run off the line between you and the target."
            acts.append(self._log("laser_geometry", hdg=self.flown["hdg"], suggest=fix))
        return [("say", say),
                self._log("readback", mistake=self.mistake["type"] if self.mistake else None)] + acts

    def _send_task(self):
        pre = []
        if self.capture_mistake and self.capture_mistake["caught"] is None and "sensor" in self.flown.get("grid", {}):
            self.capture_mistake["caught"] = False
            pre.append(self._log("mistake", type="wrong_capture", caught=False,
                                 secs=round(self.clock() - self.capture_mistake["t0"], 1)))
            self.capture_mistake = None
        t = {k: v for k, v in self.flown.items()}
        self.run_mistake = None
        if self._roll():
            self.run_mistake = self.rng.choice(RUN_MISTAKES)
        if self.run_mistake == "wrong_in_heading":
            t["hdg"] = (t["hdg"] + self.rng.choice([-60, 60])) % 360
            self.flown_hdg = t["hdg"]
        else:
            self.flown_hdg = t["hdg"]
        msg = {"t": "cas_task", "phase": "9line"}
        msg.update(t)
        self.state = "INBOUND"
        self.runs += 1
        return pre + [("send", msg), self._s("pushing", f"{self.cs}, pushing."),
                      self._log("push", run=self.runs, run_mistake=self.run_mistake)]

    # ------------------------------------------------------------ JTAC input
    def hear(self, text):
        raw = text
        text = co.clean(raw)
        n = nl.normalize(text)
        b = nl.brevity(n)
        fz = dict(co.fuzzy(n))
        acts = []
        if text != raw.lower().strip(" ,.") and re.search(r"correction|i mean|scratch that|make that", raw.lower()):
            acts.append(self._log("self_correction", heard=raw, used=text))

        if "abort" in b or fz.get("abort"):
            if "abort" not in b:
                acts.append(self._log("fumble", kind="abort", heard=raw))
            if self.run_mistake == "wrong_in_heading" and self.state in ("IN_CALLED", "INBOUND"):
                self.mistake = self._new_mistake("wrong_in_heading", "run")
                self.mistake["t0"] = self.in_time or self.clock()
                acts += self._close_mistake(True)
                self.run_mistake = None
            self.state = "HOLDING"
            self.pending_in = None
            self.confirm = None
            self.fumbles = 0
            return acts + [("send", {"t": "cas_cmd", "cmd": "abort"}), self._s("aborting", f"{self.cs}, aborting."),
                           self._log("abort")]

        # check fire / terminate: stop the attack now, like abort (always answered)
        if "check_fire" in b or "terminate" in b:
            word = "check fire" if "check_fire" in b else "terminate"
            self.state = "HOLDING"
            return acts + [("send", {"t": "cas_cmd", "cmd": "abort"}), ("say", f"{self.cs}, {word}, copy."),
                           self._log(word.replace(" ", "_"))]

        # flat out defending: sometimes he doesn't answer, or can't right now (never for an abort)
        if self.variety and self.stress_level() >= 0.8:
            r = self.vrng.random()
            if r < 0.15:
                return acts + [self._log("missed_call", heard=raw, stress=self.stress_level())]
            if r < 0.4:
                return acts + [self._s("busy", "Stand by!"), self._log("busy", heard=raw)]

        # a fuzzy clearance waiting for confirmation
        if self.confirm:
            what, until = self.confirm
            if self.clock() > until or self.state != "IN_CALLED":
                self.confirm = None
            elif "cleared_hot" in b or "affirm" in fz:
                self.confirm = None
                return acts + self._clear_hot()
            elif "negative" in fz or "continue_dry" in b:
                self.confirm = None
                if "continue_dry" in b:
                    return acts + self._dry()
                return acts + [("say", f"{self.cs}, copy, no clearance.")]

        if "nineline" in n:
            f, missing, notes = nl.parse_nineline(text)
            return acts + self._take_nineline(f, missing, notes)

        if self.partial is not None and not (set(b) & {"cleared_hot", "continue_dry", "readback_correct", "rtb", "hold"}):
            f2, _, notes = nl.parse_nineline("nine-line follows, " + text)
            got = {k: v for k, v in f2.items() if k != "restr" or v}
            # answering "say again line 3" with just the number ("six point two"), or line 5 with just the
            # target ("truck in the open"): the parser needs context those lines don't have on their own
            if not got:
                bare = re.fullmatch(r"\s*(\d+(?:\.\d+)?)\s*(?:miles|nm|nautical miles)?\s*", n)
                if "dist_nm" not in self.partial and bare:
                    got = {"dist_nm": float(bare.group(1))}
                elif "tgt" not in self.partial and "dist_nm" in self.partial and not b and re.search(r"[a-z]", n) \
                        and len(n.split()) <= 8 and not re.search(r"\b(stand ?by|wait|say again|unable|negative|affirm)\b", n):
                    got = {"tgt": text.strip(" ,.")}
            if got:
                merged = dict(self.partial)
                merged.update(got)
                have = {1: "ip", 2: "hdg", 3: "dist_nm", 4: "elev_ft", 5: "tgt", 6: "grid", 7: "mark",
                        8: "friendlies", 9: "egress"}
                missing = [k for k in nl.REQUIRED if have[k] not in merged]
                return acts + self._take_nineline(merged, missing, notes)

        corr = nl.parse_correction(text)
        if corr and self.task:
            line, part = corr
            if not part:
                return [("say", f"{self.cs}, say again line {line}.")]
            self.task.update(part)
            acts = []
            if self.mistake and self.mistake["line"] == line:
                acts += self._close_mistake(True)
            return acts + self._readback()

        if "restr" in n or "final attack heading" in n:
            # restatement of restrictions after a missed FAH in the readback
            f, _, _ = nl.parse_nineline("nine-line follows, " + text)
            if self.task and "restr" in f:
                self.task.setdefault("restr", {}).update(f["restr"])
                acts = []
                if self.mistake and self.mistake["type"] == "fah_missed":
                    acts += self._close_mistake(True)
                return acts + self._readback()

        if self.state == "AWAIT_CORRECT" and ("readback_correct" in b or "readback_correct" in fz or "affirm" in fz):
            self.fumbles = 0
            if "readback_correct" not in b:
                acts.append(self._log("fumble", kind="readback_correct", heard=raw))
                if self.coaching:
                    acts.append(("say", f"{self.cs}, copy, taking that as readback correct."))
            if self.mistake:
                acts += self._close_mistake(False)   # the error flies with the run
            return acts + self._send_task()

        if "cleared_hot" in b:
            self.fumbles = 0
            if self.state == "IN_CALLED":
                return acts + self._clear_hot()
            if self.state == "INBOUND":
                tip = " Wait for my IN call, then clear me." if self.coaching else ""
                return acts + [("say", f"{self.cs}, not in yet.{tip}"), self._log("jtac_early_clearance")]
            return acts + [("say", f"{self.cs}, unable, not on a run.")]

        if "cleared_hot" in fz and self.state == "IN_CALLED":
            # never release on a guess: ask
            self.confirm = ("cleared_hot", self.clock() + 8.0)
            return acts + [("say", f"{self.cs}, confirm cleared hot?"),
                           self._log("fumble", kind="cleared_hot", heard=raw)]

        if ("continue_dry" in b or "continue_dry" in fz) and self.state in ("IN_CALLED", "INBOUND"):
            if "continue_dry" not in b:
                acts.append(self._log("fumble", kind="continue_dry", heard=raw))
            return acts + self._dry()

        if "laser_on" in b and self.state in ("INBOUND", "IN_CALLED", "CLEARED"):
            return [("say", f"{self.cs}, copy laser on.")]

        if "reattack" in b and self.state in ("OFF", "HOLDING") and self.task:
            return self._send_task()

        if "rtb" in b:
            self.state = "RTB"
            return [("send", {"t": "cas_cmd", "cmd": "rtb"}), ("say", f"{self.cs}, RTB, thanks for the work.")]

        if "hold" in b:
            self.state = "HOLDING"
            return [("send", {"t": "cas_cmd", "cmd": "hold"}), ("say", f"{self.cs}, holding.")]

        if re.search(r"\bsay (your )?status\b|\bstatus\b", n):
            if self.clock() < self.defending_until:
                return [self._s("busy", f"{self.cs}, defending, stand by.")]
            return [("say", f"{self.cs}, {STATUS.get(self.state, 'holding')}.")]

        if "bda" in b:
            return [("say", f"{self.cs}, copy BDA."), self._log("bda")]

        if "say_again" in b or "say_again" in fz:
            return [("say", f"{self.cs}, say again your last.")] if not self.task else self._readback()

        op = tk.parse(n)
        if op:
            return acts + self._talk_on(op)

        # nothing usable: say again, and help if this keeps happening
        self.fumbles += 1
        acts.append(self._log("say_again_unclear", heard=raw, state=self.state))
        if self.coaching >= 2 or (self.coaching and self.fumbles >= 2):
            tip = tk.HOW_TO if self.state == "TALK_ON" else co.hint(self.state)
            return acts + [("say", f"{self.cs}, say again. {tip[0].upper() + tip[1:]}")]
        return acts + [("say", f"{self.cs}, say again.")]

    # ------------------------------------------------------------ pieces of hear()
    def _take_nineline(self, f, missing, notes):
        acts = []
        if missing:
            self.partial = f
            lines = " and ".join(str(m) for m in missing)
            say = f"{self.cs}, say again line {lines}."
            if self.coaching:
                say += " " + co.LINE_HELP[missing[0]].capitalize() + "."
            return [("say", say), self._log("say_again", lines=missing)]
        self.partial = None
        self.fumbles = 0
        if self.mistake:
            acts += self._close_mistake(True)
        self.task = f
        if "laser_code_invalid" in notes:
            say = f"{self.cs}, unable laser {f['mark']['code']}, say again line 7."
            if self.coaching:
                say += " " + co.LASER_HELP.capitalize() + "."
            return acts + [("say", say), self._log("bad_code", code=f["mark"]["code"])]
        if "sensor" in f["grid"]:
            if self.capture:
                f["grid"] = dict(f["grid"], cap=self.capture.get("grid", ""))
            else:
                self.state = "TALK_ON"
                return acts + [("say", f"{self.cs}, copy, line 6 by talk-on. Ready for talk-on from my crosshairs."),
                               self._log("talk_on_start")]
        return acts + self._readback()

    def _clear_hot(self):
        acts = []
        if self.run_mistake == "wrong_in_heading":
            fah = self.flown.get("restr", {}).get("fah")
            if fah and not in_fah(self.flown_hdg, fah):
                self.mistake = self._new_mistake("wrong_in_heading", "run")
                self.mistake["t0"] = self.in_time
                acts += self._close_mistake(False)
        self.state = "CLEARED"
        return acts + [("send", {"t": "cas_cmd", "cmd": "cleared_hot"}),
                       self._s("cleared_hot", f"{self.cs}, cleared hot."), self._log("cleared_hot",
                       secs_after_in=round(self.clock() - self.in_time, 1))]

    def _dry(self):
        self.state = "DRY"
        return [("send", {"t": "cas_cmd", "cmd": "continue_dry"}), ("say", f"{self.cs}, continuing dry.")]

    def _talk_on(self, op):
        self.fumbles = 0
        if self.state in ("INBOUND", "IN_CALLED", "CLEARED") and op["op"] not in ("describe", "zoom", "mode"):
            return [("say", f"{self.cs}, unable, on a run. Talk me on after I'm off.")]
        msg = {"t": "cas_cmd", "cmd": "sensor"}
        msg.update(op)
        if op["op"] == "capture":
            msg["wrong"] = bool(self._roll())
        if op["op"] == "reject":
            if self.capture_mistake and self.capture_mistake["caught"] is None:
                self.capture_mistake["caught"] = True
                dt = round(self.clock() - self.capture_mistake["t0"], 1)
                self.capture = None
                self.capture_mistake = None
                return [("send", msg), ("say", f"{self.cs}, copy, re-looking."),
                        self._log("mistake", type="wrong_capture", caught=True, secs=dt)]
            self.capture = None
        if self.state in ("HOLDING", "OFF", "DRY", "OFF_STATION") and op["op"] in ("slew_dir", "slew_to"):
            self.state = "TALK_ON" if self.task is None or "sensor" in (self.task or {}).get("grid", {}) else self.state
        return [("send", msg), ("say", f"{self.cs}, {tk.ACK[op['op']]}"), self._log("talk_on", **op)]

    # ------------------------------------------------------------ Arma events
    def event(self, ev, data=None):
        # Arma sends {"ev": "<name>", "data": {...}}; anything else (another script version, a hand-made
        # test packet) is ignored or read as empty rather than raising
        if not isinstance(ev, str) or not ev:
            return []
        data = data if isinstance(data, dict) else {}
        if "sig" in data:
            try:
                self.sig = max(0.0, min(1.0, float(data["sig"])))
            except (TypeError, ValueError):
                pass
        if ev == "station":   # Arma's clock: check in with the time he has to leave (once)
            return [] if self.checked_in else self.start(data.get("until"))
        if ev in st.SPIKES and not (ev == "defending" and data.get("lost")):
            self.stress.event(ev)
        if ev == "in" and self.state == "INBOUND":
            if self.run_mistake == "late_in" and self.pending_in is None:
                self.pending_in = self.clock() + LATE_IN_DELAY_S
                return [self._log("late_in")]
            return self._call_in()
        if ev == "ten_seconds":
            return [self._s("ten_seconds", f"{self.cs}, ten seconds.")]
        if ev == "spot":
            return [self._s("spot", f"{self.cs}, spot.")]
        if ev == "no_spot":
            # Arma says which code is lasing and which one the pilot was given: a mismatch is the JTAC's
            # to fix, so the pilot asks for the code instead of only "no spot"
            have, want = _num(data.get("have_code"), 0), _num(data.get("want_code"), 0)
            if have and want and int(have) != int(want):
                return [("say", f"{self.cs}, no spot, confirm code {ln.digits(str(int(want)))}."),
                        self._log("no_spot", have_code=int(have), want_code=int(want))]
            return [self._s("no_spot", f"{self.cs}, no spot."), self._log("no_spot")]
        if ev == "release":
            # brevity (JFIRE): "[number, weapon] AWAY" for bombs, RIFLE for an air-to-surface missile, guns
            kind = str(data.get("kind", "")).lower()
            word = {"gun": "guns", "guns": "guns", "missile": "rifle", "agm": "rifle"}.get(kind, "one away")
            return [self._s("release", f"{self.cs}, {word}.", word=word), self._log("release", kind=kind)]
        if ev == "off":
            self.state = "OFF"
            self.smoke_called = False
            eg = self.flown.get("egress", "N") if self.flown else "N"
            d = DIR_WORDS.get(eg, eg)
            return [self._s("off", f"{self.cs}, off {d}.", dir=d)]
        if ev == "defending":
            self.state = "HOLDING"
            if data.get("lost"):
                self.stress.event("lost")
                self.betty_q += ["warning"]
                self.defending_until = self.clock() + 30
                return [self._s("lost", f"{self.cs}, defending, off."), self._log("lost")]
            self.defending_until = self.clock() + 15
            self.close_call = True
            self.betty_q += ["warning"] + (["pull_up"] if _num(data.get("agl"), 9999) < 250 else [])
            bear = DIR_WORDS.get(str(data.get("bear", "")).upper(), "")
            return [self._s("defending", f"{self.cs}, defending, off.", bear=bear,
                            side=self.vrng.choice(["left", "right"])), self._log("defending")]
        if ev == "defend_over":
            self.defending_until = 0.0
            key = "defend_damaged" if (data.get("damaged") or self.stress.damaged) else "defend_over"
            return [self._s(key, f"{self.cs}, clean."), self._log("defend_over")]
        if ev == "hit":
            eng = str(data.get("engine", "")).lower()
            if eng in ("left", "right"):
                self.betty_q.append("fire_" + eng)
            else:
                self.betty_q.append("warning")
            self.defending_until = max(self.defending_until, self.clock() + 6)
            return [self._s("hit", f"{self.cs}, I'm hit.", engine=eng), self._log("hit", **data)]
        if ev == "taking_fire":
            if self.clock() - self.last_fire < 20:      # don't repeat it every burst
                return []
            self.last_fire = self.clock()
            return [self._s("taking_fire", f"{self.cs}, taking fire.", where=data.get("where", "")),
                    self._log("taking_fire", **data)]
        if ev == "smoke":
            if self.smoke_called:
                return []
            self.smoke_called = True
            return [self._s("smoke", f"{self.cs}, contact smoke.", color=data.get("color", ""))]
        if ev == "low_alt":
            self.betty_q.append("altitude")
            return [self._s("low_alt", f"{self.cs}, off.")] if self.variety and self.vrng.random() < 0.5 else []
        if ev == "bingo":
            self.state = "RTB"
            self.betty_q.append("bingo")
            return [self._s("bingo", f"{self.cs}, bingo, RTB.")]
        if ev == "sensor":
            if not data.get("los", True):
                return [("say", f"{self.cs}, no joy, {data.get('why', 'terrain in the way')}.")]
            return [("say", f"{self.cs}, {data.get('desc', 'nothing in my crosshairs')}.")]
        if ev == "captured":
            self.capture = {"grid": str(data.get("grid", "")), "desc": data.get("desc", "")}
            acts = [("say", f"{self.cs}, captured, {data.get('desc', 'target')}, grid {nl.say_grid(self.capture['grid'])}."),
                    self._log("captured", **data)]
            if data.get("wrong"):
                self.capture_mistake = {"type": "wrong_capture", "t0": self.clock(), "caught": None}
                self.mistakes.append(self.capture_mistake)
            if self.task and "sensor" in self.task.get("grid", {}):
                self.task["grid"] = dict(self.task["grid"], cap=self.capture["grid"])
                acts += self._readback()
            elif self.state == "TALK_ON":
                self.state = "HOLDING"
            return acts
        if ev == "winchester":
            # a kind of store has run out (Arma counts them; loadout sheets A10C2-LO-08..10)
            kind = STORE_WORDS.get(str(data.get("kind", "")).lower(), "on that")
            left = [STORE_WORDS.get(k, k) for k in str(data.get("left", "")).split(",") if k]
            if data.get("all") or not left:
                self.state = "RTB"
                mins = int(_num(data.get("back_min"), 20))
                return [self._s("winchester_all", f"{self.cs}, Winchester. RTB to rearm, back in {mins} minutes.", mins=mins),
                        self._log("winchester", kind=data.get("kind", ""), all=True)]
            sub = STORE_WORDS.get(str(data.get("sub", "")).lower(), "")
            text = f"{self.cs}, Winchester {kind}, still have {_and(left)}."
            if sub:
                text = f"{self.cs}, Winchester {kind}. I'll bring {sub} instead."
            return [self._s("winchester_sub" if sub else "winchester", text, kind=kind, left=_and(left), sub=sub),
                    self._log("winchester", kind=data.get("kind", ""), left=data.get("left", ""))]
        if ev == "rearmed":
            self.state = "HOLDING"
            left = [STORE_WORDS.get(k, k) for k in str(data.get("left", "")).split(",") if k]
            until = str(data.get("until", ""))
            return [self._s("rearmed", f"{self.cs}, back on station with {_and(left) or 'guns'}"
                                       f"{', until ' + until if until else ''}. Ready for tasking.",
                            left=_and(left) or "guns", until=until), self._log("rearmed", **data)]
        if ev == "unable":
            self.state = "HOLDING"
            return [("say", f"{self.cs}, unable, {data.get('why', 'no weapons')}. Holding."), self._log("unable", **data)]
        if ev == "impact":
            return [self._log("impact", **data)]
        return []

    def _call_in(self):
        self.state = "IN_CALLED"
        self.in_time = self.clock()
        self.pending_in = None
        d = compass(self.flown_hdg)
        return [self._s("in", f"{self.cs}, in from the {d}.", dir=d), self._log("in")]

    def tick(self):
        """Call about once a second: late IN calls and the clearance window."""
        now = self.clock()
        if self.pending_in is not None and now >= self.pending_in and self.state == "INBOUND":
            return self._call_in()
        if (self.variety and self.close_call and self.state in ("HOLDING", "OFF", "DRY")
                and now > self.defending_until and self.stress_level() < 0.2):
            self.close_call = False      # once he's calmed down: a dry remark about it
            return [self._s("relief", f"{self.cs}, holding.")]
        if self.state == "IN_CALLED" and now - self.in_time > CLEARANCE_WINDOW_S:
            self.state = "DRY"
            return [("send", {"t": "cas_cmd", "cmd": "continue_dry"}),
                    ("say", f"{self.cs}, no clearance, off dry."), self._log("no_clearance")]
        return []

"""Pilot brain for the AI CAS pilot: state machine plus mistake model.

Input: JTAC transmissions (text) and events from Arma ("ten_seconds", "in", "spot",
"no_spot", "release", "off", "impact", "defending", "bingo").
Output: a list of actions:
  ("say", text)        -> Piper speaks it as the pilot
  ("send", message)    -> JSON to Arma through the bridge (design section 9)
  ("log", record)      -> [CAS] line for score.py

Design: "AI CAS Pilot Design.md", sections 5 and 6. Standard library only.
"""
import random
import time

import nineline as nl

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


def say_digits(d):
    h = len(d) // 2
    return d[:h] + " " + d[h:]


class Pilot:
    def __init__(self, callsign="Hog 11", jtac="Anvil", mistake_level=1, seed=None, clock=time.monotonic):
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
    def start(self):
        """Pilot checks in."""
        self.state = "HOLDING"
        return [("say", f"{self.jtac}, {self.cs}, checking in, one A-10, "
                        "two GBU-12, two Mavericks, 30 millimeter, laser and IR capable, "
                        "forty minutes play time, ready for tasking.")]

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
        return [("say", f"{self.cs}, " + ", ".join(parts) + "."),
                self._log("readback", mistake=self.mistake["type"] if self.mistake else None)]

    def _send_task(self):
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
        return [("send", msg), ("say", f"{self.cs}, pushing."),
                self._log("push", run=self.runs, run_mistake=self.run_mistake)]

    # ------------------------------------------------------------ JTAC input
    def hear(self, text):
        n = nl.normalize(text)
        b = nl.brevity(n)

        if "abort" in b:
            acts = []
            if self.run_mistake == "wrong_in_heading" and self.state in ("IN_CALLED", "INBOUND"):
                self.mistake = self._new_mistake("wrong_in_heading", "run")
                self.mistake["t0"] = self.in_time or self.clock()
                acts += self._close_mistake(True)
                self.run_mistake = None
            self.state = "HOLDING"
            self.pending_in = None
            return acts + [("send", {"t": "cas_cmd", "cmd": "abort"}), ("say", f"{self.cs}, aborting."),
                           self._log("abort")]

        if "nineline" in n:
            f, missing, notes = nl.parse_nineline(text)
            if missing:
                self.partial = f
                lines = " and ".join(str(m) for m in missing)
                return [("say", f"{self.cs}, say again line {lines}."),
                        self._log("say_again", lines=missing)]
            acts = []
            if self.mistake:
                acts += self._close_mistake(True)
            self.task = f
            if "laser_code_invalid" in notes:
                return acts + [("say", f"{self.cs}, unable laser {f['mark']['code']}, say again line 7."),
                               self._log("bad_code", code=f["mark"]["code"])]
            return acts + self._readback()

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

        if "readback_correct" in b and self.state == "AWAIT_CORRECT":
            acts = []
            if self.mistake:
                acts += self._close_mistake(False)   # the error flies with the run
            return acts + self._send_task()

        if "cleared_hot" in b:
            if self.state == "IN_CALLED":
                acts = []
                if self.run_mistake == "wrong_in_heading":
                    fah = self.flown.get("restr", {}).get("fah")
                    if fah and not in_fah(self.flown_hdg, fah):
                        self.mistake = self._new_mistake("wrong_in_heading", "run")
                        self.mistake["t0"] = self.in_time
                        acts += self._close_mistake(False)
                self.state = "CLEARED"
                return acts + [("send", {"t": "cas_cmd", "cmd": "cleared_hot"}),
                               ("say", f"{self.cs}, cleared hot."), self._log("cleared_hot",
                               secs_after_in=round(self.clock() - self.in_time, 1))]
            if self.state == "INBOUND":
                return [("say", f"{self.cs}, not in yet."), self._log("jtac_early_clearance")]
            return [("say", f"{self.cs}, unable, not on a run.")]

        if "continue_dry" in b and self.state in ("IN_CALLED", "INBOUND"):
            self.state = "DRY"
            return [("send", {"t": "cas_cmd", "cmd": "continue_dry"}), ("say", f"{self.cs}, continuing dry.")]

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

        if "bda" in b:
            return [("say", f"{self.cs}, copy BDA."), self._log("bda")]

        if "say_again" in b:
            return [("say", f"{self.cs}, say again your last.")] if not self.task else self._readback()

        return [("say", f"{self.cs}, say again.")]

    # ------------------------------------------------------------ Arma events
    def event(self, ev, data=None):
        data = data or {}
        if ev == "in" and self.state == "INBOUND":
            if self.run_mistake == "late_in" and self.pending_in is None:
                self.pending_in = self.clock() + LATE_IN_DELAY_S
                return [self._log("late_in")]
            return self._call_in()
        if ev == "ten_seconds":
            return [("say", f"{self.cs}, ten seconds.")]
        if ev == "spot":
            return [("say", f"{self.cs}, spot.")]
        if ev == "no_spot":
            return [("say", f"{self.cs}, no spot."), self._log("no_spot")]
        if ev == "off":
            self.state = "OFF"
            eg = self.flown.get("egress", "N") if self.flown else "N"
            return [("say", f"{self.cs}, off {DIR_WORDS.get(eg, eg)}.")]
        if ev == "defending":
            self.state = "HOLDING"
            return [("say", f"{self.cs}, defending, off."), self._log("defending")]
        if ev == "bingo":
            self.state = "RTB"
            return [("say", f"{self.cs}, bingo, RTB.")]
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
        return [("say", f"{self.cs}, in from the {compass(self.flown_hdg)}."), self._log("in")]

    def tick(self):
        """Call about once a second: late IN calls and the clearance window."""
        now = self.clock()
        if self.pending_in is not None and now >= self.pending_in and self.state == "INBOUND":
            return self._call_in()
        if self.state == "IN_CALLED" and now - self.in_time > CLEARANCE_WINDOW_S:
            self.state = "DRY"
            return [("send", {"t": "cas_cmd", "cmd": "continue_dry"}),
                    ("say", f"{self.cs}, no clearance, off dry."), self._log("no_clearance")]
        return []

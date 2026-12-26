"""Tests for the 9-line parser and pilot brain. Run from voice/: python3 -m unittest discover tests -v"""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import nineline as nl  # noqa: E402
import brain  # noqa: E402

NINE = ("Hog one one, Anvil, nine-line follows. IP Alpha, heading two seven zero, offset left, "
        "six point two, two one zero zero feet, BMP in the open, grid three eight tango lima mike "
        "one two three four five six, laser one six eight eight, friendlies south eight hundred, "
        "egress north. Remarks, final attack heading two four zero to three zero zero.")

WHISPER_STYLE = ("Hog 11, Anvil, 9-line follows. IP Bravo, heading 095, 4.5, 850 feet, "
                 "two trucks by the barn, grid 38T LM 4521 8833, laser 1511, friendlies west 1.2 klicks, "
                 "egress south.")


class Clock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


class TestNormalize(unittest.TestCase):
    def test_spoken_digits_merge(self):
        self.assertIn("heading 270", nl.normalize("heading two seven zero"))

    def test_niner_tree_fife(self):
        self.assertIn("395", nl.normalize("tree niner fife"))

    def test_phrases_do_not_merge(self):
        n = nl.normalize("6.2, 2100 feet")
        self.assertIn("6.2", n)
        self.assertIn("2100 feet", n)

    def test_hundreds(self):
        self.assertIn("800", nl.normalize("eight hundred"))

    def test_nineline_header_spellings(self):
        # Whisper writes the header many ways; all must be recognised
        for s in ("nine line follows", "Nine-Line follows.", "9 line follows", "9-line follows",
                  "nineline follows", "9 lines follow", "nine line, IP alpha"):
            self.assertIn("nineline", nl.normalize(s), s)
        # ...but a distance ending in 9 followed by a line number is not a header
        for s in ("6.9 line 4", "six point nine line four", "line nine"):
            self.assertNotIn("nineline", nl.normalize(s), s)
        p = brain.Pilot(mistake_level=0, seed=1, clock=Clock())
        p.start()
        p.hear(NINE.replace("nine-line follows", "nine line follows"))
        self.assertEqual(p.state, "AWAIT_CORRECT")

    def test_nato_letters(self):
        self.assertIn("L M", nl.normalize("lima mike"))


class TestNineLine(unittest.TestCase):
    def test_full_spoken(self):
        f, missing, notes = nl.parse_nineline(NINE)
        self.assertEqual(missing, [])
        self.assertEqual(f["ip"]["name"], "A")
        self.assertEqual(f["hdg"], 270)
        self.assertEqual(f["offset"], "left")
        self.assertAlmostEqual(f["dist_nm"], 6.2)
        self.assertEqual(f["elev_ft"], 2100)
        self.assertEqual(f["tgt"], "bmp in the open")
        self.assertEqual(f["grid"], {"zone": "38T", "square": "LM", "digits": "123456"})
        self.assertEqual(f["mark"], {"type": "laser", "code": 1688})
        self.assertEqual(f["friendlies"], {"dir": "S", "m": 800})
        self.assertEqual(f["egress"], "N")
        self.assertEqual(f["restr"]["fah"], [240, 300])

    def test_whisper_digits_and_klicks(self):
        f, missing, _ = nl.parse_nineline(WHISPER_STYLE)
        self.assertEqual(missing, [])
        self.assertEqual(f["hdg"], 95)
        self.assertEqual(f["grid"]["digits"], "45218833")
        self.assertEqual(f["friendlies"], {"dir": "W", "m": 1200})

    def test_missing_lines_reported(self):
        f, missing, _ = nl.parse_nineline("Hog 11, nine-line follows, IP alpha, heading 270, 6, 2100 feet")
        self.assertIn(6, missing)
        self.assertIn(8, missing)
        self.assertNotIn(2, missing)

    def test_numbered_style(self):
        t = ("nine-line follows, line 1 IP charlie, line 2 heading 180, line 3 5, line 4 1500 feet, "
             "line 5 infantry in trench, line 6 grid LM 111222, line 7 smoke, line 8 friendlies north 600, "
             "line 9 egress east")
        f, missing, _ = nl.parse_nineline(t)
        self.assertEqual(missing, [])
        self.assertEqual(f["mark"]["type"], "smoke")
        self.assertEqual(f["tgt"], "infantry in trench")

    def test_trp(self):
        f, _, _ = nl.parse_nineline(NINE.replace("grid three eight tango lima mike one two three four five six", "TRP 3"))
        self.assertEqual(f["grid"], {"trp": "3"})

    def test_invalid_laser_code_flagged(self):
        _, _, notes = nl.parse_nineline(NINE.replace("one six eight eight", "one eight eight eight"))
        self.assertIn("laser_code_invalid", notes)

    def test_laser_code_rules(self):
        self.assertTrue(nl.laser_code_ok(1688))
        self.assertTrue(nl.laser_code_ok(1111))
        self.assertFalse(nl.laser_code_ok(1888))
        self.assertFalse(nl.laser_code_ok(1609))

    def test_danger_close(self):
        f, _, _ = nl.parse_nineline(NINE + " Danger close.")
        self.assertTrue(f["restr"]["danger_close"])


class TestCorrections(unittest.TestCase):
    def test_grid(self):
        self.assertEqual(nl.parse_correction("Correction, line six, grid lima mike one two three four five nine"),
                         (6, {"grid": {"square": "LM", "digits": "123459"}}))

    def test_friendlies(self):
        self.assertEqual(nl.parse_correction("correction line 8 friendlies east 1 2 0 0"),
                         (8, {"friendlies": {"dir": "E", "m": 1200}}))

    def test_elevation_without_feet(self):
        self.assertEqual(nl.parse_correction("correction line 4 two two zero zero"), (4, {"elev_ft": 2200}))

    def test_heading_offset(self):
        self.assertEqual(nl.parse_correction("Correction line 2 heading 3 1 0 offset right"),
                         (2, {"hdg": 310, "offset": "right"}))

    def test_not_a_correction(self):
        self.assertIsNone(nl.parse_correction("line 6 grid 123456"))


class TestBrevity(unittest.TestCase):
    def test_abort(self):
        self.assertIn("abort", nl.brevity(nl.normalize("Abort, abort, abort")))

    def test_continue_dry_not_continue(self):
        b = nl.brevity(nl.normalize("continue dry"))
        self.assertIn("continue_dry", b)
        self.assertNotIn("continue", b)

    def test_hold_fire_is_not_hold(self):
        self.assertNotIn("hold", nl.brevity(nl.normalize("hold fire")))


def says(acts):
    return [a[1] for a in acts if a[0] == "say"]


def sends(acts):
    return [a[1] for a in acts if a[0] == "send"]


def logs(acts):
    return [a[1] for a in acts if a[0] == "log"]


class TestPilotPerfect(unittest.TestCase):
    def setUp(self):
        self.clk = Clock()
        self.p = brain.Pilot(mistake_level=0, seed=1, clock=self.clk)
        self.p.start()

    def run_to_in(self):
        rb = self.p.hear(NINE)
        self.assertEqual(self.p.state, "AWAIT_CORRECT")
        self.assertIn("grid 38T LM 123 456", says(rb)[0])
        self.assertIn("final attack heading 240 to 300", says(rb)[0])
        acts = self.p.hear("Hog 11, readback correct")
        task = sends(acts)[0]
        self.assertEqual(task["t"], "cas_task")
        self.assertEqual(task["grid"]["digits"], "123456")
        self.assertEqual(self.p.state, "INBOUND")
        acts = self.p.event("in")
        self.assertEqual(self.p.state, "IN_CALLED")
        self.assertIn("in from the east", says(acts)[0])

    def test_bare_answers_to_say_again(self):
        # the pilot asks for line 3 "like six point two": that answer alone must be taken, and line 5 too
        acts = self.p.hear("Hog 11, Anvil, nine-line follows, IP Alpha, heading 270, offset left, 2100 feet, "
                           "grid 38T LM 123 456, laser 1688, friendlies south 800, egress north")
        self.assertIn("say again line 3 and 5", says(acts)[0])
        self.assertIn("say again line 5", says(self.p.hear("six point two"))[0])
        self.assertIn("say again", says(self.p.hear("stand by"))[0])      # not taken as the target
        acts = self.p.hear("two trucks in the open")
        self.assertEqual(self.p.state, "AWAIT_CORRECT")
        self.assertEqual(self.p.task["dist_nm"], 6.2)
        self.assertEqual(self.p.task["tgt"], "two trucks in the open")

    def test_winchester_and_rearm_calls(self):
        # one kind out, others left
        self.assertEqual(says(self.p.event("winchester", {"kind": "lgb", "left": "bomb,gun", "all": False})),
                         ["Hog 11, Winchester GBUs, still have Mark 82s and guns."])
        # the asked-for kind is out: he says what he'll bring instead
        self.assertEqual(says(self.p.event("winchester", {"kind": "bomb", "left": "gun", "all": False, "sub": "gun"})),
                         ["Hog 11, Winchester Mark 82s. I'll bring guns instead."])
        # out of everything: RTB to rearm, then back on station
        acts = self.p.event("winchester", {"kind": "gun", "left": "", "all": True, "back_min": 20})
        self.assertEqual(says(acts), ["Hog 11, Winchester. RTB to rearm, back in 20 minutes."])
        self.assertEqual(self.p.state, "RTB")
        acts = self.p.event("rearmed", {"left": "lgb,bomb,gun", "until": "1430"})
        self.assertEqual(says(acts), ["Hog 11, back on station with GBUs, Mark 82s and guns, until 1430. Ready for tasking."])
        self.assertEqual(self.p.state, "HOLDING")
        # malformed data never raises
        self.p.event("winchester", {"kind": None, "left": 5, "all": "x", "back_min": "soon"})
        self.p.event("rearmed", {"left": None})

    def test_release_and_code_mismatch_calls(self):
        self.assertEqual(says(self.p.event("release", {"kind": "lgb"})), ["Hog 11, one away."])
        self.assertEqual(says(self.p.event("release", {"kind": "gun"})), ["Hog 11, guns."])
        self.assertEqual(says(self.p.event("release", {"kind": "missile"})), ["Hog 11, rifle."])
        self.assertEqual(says(self.p.event("no_spot", {"have_code": 1511, "want_code": 1688})),
                         ["Hog 11, no spot, confirm code one six eight eight."])
        self.assertEqual(says(self.p.event("no_spot", {"have_code": 0, "want_code": 1688})), ["Hog 11, no spot."])

    def test_ordnance_reaches_arma(self):
        # Arma's attack reads "ord": the JTAC's choice of weapon has to be in the task it gets
        import nineline as nl
        acts = self.p.hear("Hog 11, Anvil, nine-line follows, IP Alpha, heading 270, offset left, 6.2, 2100 feet, "
                           "truck in the open, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north, "
                           "ordnance guns")
        sent = [m for a, m in acts if a == "send"] + [m for a, m in self.p.hear("readback correct") if a == "send"]
        self.assertTrue(any(m.get("t") == "cas_task" and m.get("ord") == "gun" for m in sent), sent)
        for words, want in [("GBU-12", "lgb"), ("mk 82", "bomb"), ("30 mike mike", "gun"), ("no guns", None), ("", None)]:
            self.assertEqual(nl.ord_of(nl.normalize(words)), want, words)

    def test_happy_path(self):
        self.run_to_in()
        self.clk.t += 5
        acts = self.p.hear("Hog 11, cleared hot")
        self.assertEqual(sends(acts)[0], {"t": "cas_cmd", "cmd": "cleared_hot"})
        self.assertEqual(self.p.state, "CLEARED")
        self.assertIn("off north", says(self.p.event("off"))[0])

    def test_abort_any_time(self):
        self.run_to_in()
        acts = self.p.hear("abort abort abort")
        self.assertEqual(sends(acts)[0]["cmd"], "abort")
        self.assertEqual(self.p.state, "HOLDING")

    def test_early_clearance_refused(self):
        self.p.hear(NINE)
        self.p.hear("readback correct")
        acts = self.p.hear("cleared hot")
        self.assertEqual(sends(acts), [])
        self.assertEqual(logs(acts)[0]["ev"], "jtac_early_clearance")

    def test_clearance_window_goes_dry(self):
        self.run_to_in()
        self.clk.t += brain.CLEARANCE_WINDOW_S + 1
        acts = self.p.tick()
        self.assertEqual(sends(acts)[0]["cmd"], "continue_dry")
        self.assertEqual(self.p.state, "DRY")

    def test_say_again_missing(self):
        acts = self.p.hear("nine-line follows, IP alpha, heading 270")
        self.assertIn("say again line", says(acts)[0])

    def test_bad_code_rejected(self):
        acts = self.p.hear(NINE.replace("one six eight eight", "one eight eight eight"))
        self.assertIn("unable laser 1888", says(acts)[0])

    def test_reattack(self):
        self.run_to_in()
        self.p.hear("cleared hot")
        self.p.event("off")
        acts = self.p.hear("re-attack")
        self.assertEqual(sends(acts)[0]["t"], "cas_task")


class TestMistakes(unittest.TestCase):
    def find_seed(self, kind, level=3):
        for seed in range(500):
            p = brain.Pilot(mistake_level=level, seed=seed, clock=Clock())
            p.start()
            p.hear(NINE)
            if p.mistake and p.mistake["type"] == kind:
                return p
        self.fail("no seed produced " + kind)

    def test_grid_digit_caught_by_correction(self):
        p = self.find_seed("grid_digit")
        self.assertNotEqual(p.flown["grid"]["digits"], "123456")
        acts = p.hear("Correction, line 6, grid three eight tango lima mike one two three four five six")
        caught = [l for l in logs(acts) if l["ev"] == "mistake"]
        self.assertTrue(caught[0]["caught"])

    def test_grid_digit_missed_flies_wrong_grid(self):
        p = self.find_seed("grid_digit")
        acts = p.hear("readback correct")
        missed = [l for l in logs(acts) if l["ev"] == "mistake"]
        self.assertFalse(missed[0]["caught"])
        self.assertNotEqual(sends(acts)[0]["grid"]["digits"], "123456")

    def test_fah_missed_caught_by_restating(self):
        p = self.find_seed("fah_missed")
        acts = p.hear("Restrictions, final attack heading two four zero to three zero zero")
        self.assertTrue([l for l in logs(acts) if l["ev"] == "mistake"][0]["caught"])

    def test_laser_code_mistake_changes_code(self):
        p = self.find_seed("laser_code")
        self.assertNotEqual(p.flown["mark"]["code"], 1688)

    def test_level_zero_never_errs(self):
        for seed in range(200):
            p = brain.Pilot(mistake_level=0, seed=seed, clock=Clock())
            p.start()
            p.hear(NINE)
            self.assertIsNone(p.mistake)

    def test_late_in(self):
        for seed in range(500):
            clk = Clock()
            p = brain.Pilot(mistake_level=3, seed=seed, clock=clk)
            p.start(); p.hear(NINE)
            if p.mistake:
                continue
            p.hear("readback correct")
            if p.run_mistake == "late_in":
                self.assertEqual(says(p.event("in")), [])
                clk.t += brain.LATE_IN_DELAY_S
                self.assertIn("in from", says(p.tick())[0])
                return
        self.fail("no late_in seed")

    def test_wrong_in_heading_cleared_is_missed(self):
        for seed in range(500):
            clk = Clock()
            p = brain.Pilot(mistake_level=3, seed=seed, clock=clk)
            p.start(); p.hear(NINE)
            if p.mistake:
                continue
            p.hear("readback correct")
            if p.run_mistake == "wrong_in_heading" and not brain.in_fah(p.flown_hdg, [240, 300]):
                p.event("in")
                acts = p.hear("cleared hot")
                self.assertFalse([l for l in logs(acts) if l["ev"] == "mistake"][0]["caught"])
                return
        self.fail("no wrong_in_heading seed")


if __name__ == "__main__":
    unittest.main()

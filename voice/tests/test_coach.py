"""Fumbles, coaching and sensor talk-on.  python -m unittest discover tests -v"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import brain  # noqa: E402
import coach  # noqa: E402
import nineline as nl  # noqa: E402
import talkon  # noqa: E402

NINE = ("Hog one one, Anvil, nine-line follows. IP Alpha, heading two seven zero, offset left, "
        "six point two, two one zero zero feet, BMP in the open, grid three eight tango lima mike "
        "one two three four five six, laser one six eight eight, friendlies south eight hundred, "
        "egress north. Remarks, final attack heading two four zero to three zero zero.")


class Clock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


def says(acts):
    return [a[1] for a in acts if a[0] == "say"]


def sends(acts):
    return [a[1] for a in acts if a[0] == "send"]


def logs(acts):
    return [a[1] for a in acts if a[0] == "log"]


class TestClean(unittest.TestCase):
    def test_fillers_and_stutters(self):
        self.assertEqual(coach.clean("uh, cleared, cleared hot"), "cleared hot")
        self.assertEqual(coach.clean("Hog 11 um cleared cleared hot"), "hog 11 cleared hot")
        self.assertEqual(coach.clean("abort abort abort"), "abort abort abort")

    def test_self_correction_number(self):
        c = coach.clean("heading two seven zero, correction, two niner zero, six point two")
        f, _, _ = nl.parse_nineline("nine-line follows, IP alpha, " + c)
        self.assertEqual(f["hdg"], 290)

    def test_self_correction_keyword(self):
        c = coach.clean("grid one two three four five six I mean grid one two three four five seven")
        self.assertEqual(nl._grid(nl.normalize(c))["digits"], "123457")

    def test_correction_line_left_alone(self):
        self.assertIn("correction", coach.clean("correction, line 6, grid 123 457"))

    def test_digits_are_not_stutters(self):
        self.assertIn("one one", coach.clean("hog one one"))


class TestFuzzy(unittest.TestCase):
    def test_misheard(self):
        self.assertIn("cleared_hot", dict(coach.fuzzy("clear hot")))
        self.assertIn("cleared_hot", dict(coach.fuzzy("cleared hop")))
        self.assertIn("abort", dict(coach.fuzzy("a board a board")))
        self.assertIn("continue_dry", dict(coach.fuzzy("continued dry")))
        self.assertIn("readback_correct", dict(coach.fuzzy("read back is correct")))

    def test_about_is_not_abort(self):
        self.assertNotIn("abort", dict(coach.fuzzy("about three hundred meters north")))

    def test_unrelated(self):
        self.assertEqual(coach.fuzzy("the weather is nice"), [])


class TestTalkOn(unittest.TestCase):
    def p(self, s):
        return talkon.parse(nl.normalize(s))

    def test_slews(self):
        self.assertEqual(self.p("from your crosshairs, north three hundred"), {"op": "slew_dir", "dir": "N", "m": 300})
        self.assertEqual(self.p("slew west two hundred meters"), {"op": "slew_dir", "dir": "W", "m": 200})
        self.assertEqual(self.p("come toward me five hundred"), {"op": "slew_dir", "dir": "toward", "m": 500})
        self.assertEqual(self.p("400 away from me"), {"op": "slew_dir", "dir": "away", "m": 400})
        self.assertEqual(self.p("slew to TRP 3"), {"op": "slew_to", "grid": {"trp": "3"}})
        self.assertEqual(self.p("look at my position"), {"op": "slew_to", "grid": {"jtac": "1"}})

    def test_other_ops(self):
        self.assertEqual(self.p("what do you see")["op"], "describe")
        self.assertEqual(self.p("that's your target")["op"], "capture")
        self.assertEqual(self.p("negative, wrong one")["op"], "reject")
        self.assertEqual(self.p("zoom in"), {"op": "zoom", "dir": "in"})
        self.assertEqual(self.p("black hot"), {"op": "mode", "mode": "bhot"})

    def test_not_talk_on(self):
        self.assertIsNone(self.p("cleared hot"))
        self.assertIsNone(self.p("readback correct"))

    def test_line6_talk_on(self):
        f, missing, _ = nl.parse_nineline(NINE.replace(
            "grid three eight tango lima mike one two three four five six", "target location talk-on"))
        self.assertEqual(f["grid"], {"sensor": "1"})
        self.assertNotIn(6, missing)


class TestPilotForgiving(unittest.TestCase):
    def setUp(self):
        self.clk = Clock()
        self.p = brain.Pilot(mistake_level=0, seed=1, clock=self.clk)
        self.p.start()

    def to_in(self):
        self.p.hear(NINE)
        self.p.hear("readback correct")
        self.p.event("in")
        self.assertEqual(self.p.state, "IN_CALLED")

    def test_fuzzy_cleared_hot_is_confirmed_first(self):
        self.to_in()
        acts = self.p.hear("Hog 11, clear hot")
        self.assertEqual(sends(acts), [])                       # no release on a guess
        self.assertIn("confirm cleared hot", says(acts)[0])
        acts = self.p.hear("affirm")
        self.assertEqual(sends(acts), [{"t": "cas_cmd", "cmd": "cleared_hot"}])

    def test_fuzzy_confirm_negative(self):
        self.to_in()
        self.p.hear("clear hot")
        acts = self.p.hear("negative")
        self.assertEqual(sends(acts), [])
        self.assertEqual(self.p.state, "IN_CALLED")

    def test_confirm_expires(self):
        self.to_in()
        self.p.hear("clear hot")
        self.clk.t += 10
        self.assertEqual(sends(self.p.hear("affirm")), [])

    def test_stuttered_clearance(self):
        self.to_in()
        acts = self.p.hear("uh, cleared, cleared hot")
        self.assertEqual(sends(acts), [{"t": "cas_cmd", "cmd": "cleared_hot"}])

    def test_fuzzy_abort_acts_at_once(self):
        self.to_in()
        acts = self.p.hear("a board a board a board")
        self.assertEqual(sends(acts), [{"t": "cas_cmd", "cmd": "abort"}])
        self.assertTrue(any(l["ev"] == "fumble" for l in logs(acts)))

    def test_nineline_in_pieces(self):
        part = NINE.split(", friendlies")[0]          # lines 1-7 and no 8, 9
        acts = self.p.hear(part)
        self.assertIn("say again line 8 and 9", says(acts)[0])
        self.assertIn("friendlies", says(acts)[0].lower())  # coaching: what line 8 is
        acts = self.p.hear("friendlies south eight hundred, egress north")
        self.assertEqual(self.p.state, "AWAIT_CORRECT")
        self.assertIn("friendlies south 800", says(acts)[0])

    def test_self_corrected_heading(self):
        acts = self.p.hear(NINE.replace("heading two seven zero", "heading two seven zero, correction, two niner zero"))
        self.assertEqual(self.p.task["hdg"], 290)
        self.assertTrue(any(l["ev"] == "self_correction" for l in logs(acts)))

    def test_coaching_after_two_fumbles(self):
        self.assertEqual(says(self.p.hear("blah blah")), ["Hog 11, say again."])
        self.assertIn("nine-line", says(self.p.hear("hmm what was it"))[0])

    def test_coaching_off(self):
        p = brain.Pilot(mistake_level=0, seed=1, clock=self.clk, coaching=0)
        p.start()
        p.hear("blah")
        self.assertEqual(says(p.hear("blah")), ["Hog 11, say again."])

    def test_early_clearance_coached(self):
        self.p.hear(NINE)
        self.p.hear("readback correct")
        self.assertIn("Wait for my IN call", says(self.p.hear("cleared hot"))[0])

    def test_readback_affirm_accepted(self):
        self.p.hear(NINE)
        acts = self.p.hear("yep")
        self.assertEqual(sends(acts)[0]["t"], "cas_task")


class TestPilotTalkOn(unittest.TestCase):
    def setUp(self):
        self.clk = Clock()
        self.p = brain.Pilot(mistake_level=0, seed=1, clock=self.clk)
        self.p.start()

    def test_full_talk_on(self):
        nine = NINE.replace("grid three eight tango lima mike one two three four five six", "talk-on")
        acts = self.p.hear(nine)
        self.assertEqual(self.p.state, "TALK_ON")
        self.assertIn("Ready for talk-on", says(acts)[0])
        acts = self.p.hear("from your crosshairs, north three hundred")
        self.assertEqual(sends(acts)[0], {"t": "cas_cmd", "cmd": "sensor", "op": "slew_dir", "dir": "N", "m": 300})
        acts = self.p.event("sensor", {"los": True, "desc": "contact, a road junction, a truck 40 meters east"})
        self.assertIn("road junction", says(acts)[0])
        acts = self.p.hear("that's your target")
        self.assertEqual(sends(acts)[0]["op"], "capture")
        self.assertFalse(sends(acts)[0]["wrong"])
        acts = self.p.event("captured", {"desc": "a truck", "grid": "123456", "wrong": False})
        joined = " ".join(says(acts))
        self.assertIn("captured, a truck, grid 123 456", joined)
        self.assertIn("captured target, grid 123 456", joined)   # readback
        self.assertEqual(self.p.state, "AWAIT_CORRECT")
        task = sends(self.p.hear("readback correct"))[0]
        self.assertEqual(task["grid"]["sensor"], "1")

    def test_wrong_capture_caught(self):
        p = brain.Pilot(mistake_level=3, seed=2, clock=self.clk)
        p.start()
        p.hear(NINE.replace("grid three eight tango lima mike one two three four five six", "talk-on"))
        p.event("captured", {"desc": "a white truck", "grid": "123460", "wrong": True})
        acts = p.hear("negative, wrong one")
        self.assertEqual(sends(acts)[0]["op"], "reject")
        self.assertTrue(any(l.get("type") == "wrong_capture" and l["caught"] for l in logs(acts)))

    def test_wrong_capture_missed(self):
        p = brain.Pilot(mistake_level=0, seed=2, clock=self.clk)
        p.start()
        p.hear(NINE.replace("grid three eight tango lima mike one two three four five six", "talk-on"))
        p.event("captured", {"desc": "a white truck", "grid": "123460", "wrong": True})
        acts = p.hear("readback correct")
        self.assertTrue(any(l.get("type") == "wrong_capture" and l["caught"] is False for l in logs(acts)))

    def test_no_joy(self):
        self.assertIn("no joy", says(self.p.event("sensor", {"los": False, "why": "a ridge in the way"}))[0])

    def test_talk_on_refused_on_a_run(self):
        self.p.hear(NINE)
        self.p.hear("readback correct")
        self.assertIn("unable", says(self.p.hear("slew north 200"))[0])
        self.assertEqual(sends(self.p.hear("what do you see"))[0]["op"], "describe")


if __name__ == "__main__":
    unittest.main()

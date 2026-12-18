"""Stress model, line bank, radio-number speech, the brain's stressed behaviour, and the sound renderer."""
import os
import random
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import brain  # noqa: E402
import lines as ln  # noqa: E402
import stress as st  # noqa: E402


class Clock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t


class TestStress(unittest.TestCase):
    def test_rises_holds_and_eases_off(self):
        c = Clock()
        s = st.Stress(c)
        self.assertEqual(s.level(), 0.0)
        s.event("defending")
        c.t = 5
        self.assertEqual(s.level(), 1.0)
        c.t = 12 + 25          # one time constant after the hold
        self.assertLess(s.level(), 0.4)
        self.assertGreater(s.level(), 0.3)
        c.t = 12 + 120
        self.assertLess(s.level(), 0.01)

    def test_phase_floor_and_damage(self):
        c = Clock()
        s = st.Stress(c)
        s.set_phase("CLEARED")
        self.assertEqual(s.level(), 0.35)
        s.set_phase("HOLDING")
        s.event("hit")
        c.t = 1000
        self.assertEqual(s.level(), st.DAMAGED_FLOOR)

    def test_smaller_event_does_not_lower_it(self):
        c = Clock()
        s = st.Stress(c)
        s.event("defending")
        c.t = 2
        s.event("ten_seconds")
        self.assertEqual(s.level(), 1.0)


class TestLines(unittest.TestCase):
    def test_swearing_off_never_swears(self):
        r = random.Random(1)
        for key in ln.L:
            for lvl in (0.0, 0.5, 1.0):
                for _ in range(20):
                    t = ln.pick(key, lvl, r, False, cs="Hog 11", dir="east", bear="east", side="left",
                                where="the treeline", engine="left", color="red")
                    if t:
                        self.assertIsNone(ln.SWEAR.search(t), t)

    def test_panic_lines_can_swear(self):
        r = random.Random(3)
        got = {ln.pick("defending", 1.0, r, True, cs="Hog 11", bear="east", side="left") for _ in range(60)}
        self.assertTrue(any(ln.SWEAR.search(t) for t in got))

    def test_missing_details_dont_leave_holes(self):
        r = random.Random(2)
        for _ in range(50):
            for key in ("taking_fire", "defending", "hit", "smoke"):
                t = ln.pick(key, 0.9, r, True, cs="Hog 11", where="", bear="", side="", engine="", color="")
                self.assertNotRegex(t, r"\{|\s[!.,]|from !|,\s*!")

    def test_speakable_numbers(self):
        s = ln.speakable("Hog 11, 2100 feet, grid 38T LM 123 456, laser 1688, friendlies south 800, "
                         "final attack heading 240 to 300, two GBU-12, 30 millimeter, RTB.")
        for part in ("Hog one one", "two thousand one hundred feet", "three eight Tango, Lima Mike",
                     "one two three four five six", "laser one six eight eight", "south eight hundred",
                     "heading two four zero to three zero zero", "G-B-U twelve", "thirty millimeter", "R-T-B"):
            self.assertIn(part, s)

    def test_spelled_letters_use_military_alphabet(self):
        self.assertIn("T-R-P Charlie", ln.speakable("Hog 11, 2100 feet, TRP C, friendlies south 800."))
        self.assertIn("I-P Alpha", ln.speakable("pushing from IP A."))
        self.assertIn("grid Lima Mike one two three", ln.speakable("grid LM 123 456"))
        self.assertIn("three eight Tango, Lima Mike", ln.speakable("grid 38T LM 123 456"))
        self.assertIn("T-R-P three", ln.speakable("TRP 3"))

    def test_lettered_trp_is_understood(self):
        import nineline as nl
        self.assertEqual(nl._grid(nl.normalize("TRP alpha")), {"trp": "A"})
        self.assertEqual(nl._grid(nl.normalize("TRP three")), {"trp": "3"})

    def test_military_time(self):
        self.assertIn("on station until fifteen thirty,", ln.speakable("Hog 11, on station until 1530, ready."))
        self.assertEqual(ln.mil_time("1500"), "fifteen hundred")
        self.assertEqual(ln.mil_time("0905"), "zero nine oh five")
        self.assertEqual(ln.mil_time("0030"), "zero zero thirty")

    def test_humanize_self_correction_ends_on_the_right_number(self):
        r = random.Random(0)
        base = ln.speakable("Hog 11, laser 1688, friendlies south 800.")
        seen = False
        for _ in range(200):
            h = ln.humanize(base, 0.1, r)
            if "correction" in h:
                seen = True
                self.assertIn("correction, one six eight eight", h)
        self.assertTrue(seen)
        self.assertEqual(ln.humanize(base, 0.9, r), base)   # no time for that when panicking


def says(acts):
    return [p for k, p in acts if k == "say"]


class TestBrainUnderStress(unittest.TestCase):
    def setUp(self):
        self.c = Clock()
        self.p = brain.Pilot(seed=4, clock=self.c, mistake_level=0, variety=True, swearing=True)
        self.p.start()

    def test_defending_spikes_stress_betty_and_cockpit(self):
        a = self.p.event("defending", {"bear": "E", "agl": 120, "sig": 0.6})
        self.assertTrue(says(a))
        self.assertGreaterEqual(self.p.stress_level(), 0.99)
        ctx = self.p.voice_ctx()
        self.assertTrue(ctx["defending"])
        self.assertEqual(ctx["betty"], ["warning", "pull_up"])
        self.assertAlmostEqual(ctx["sig"], 0.6)
        self.assertEqual(self.p.voice_ctx()["betty"], [])     # Betty only once

    def test_abort_always_answered_even_in_panic(self):
        self.p.event("defending", {})
        for _ in range(30):
            self.assertIn(("send", {"t": "cas_cmd", "cmd": "abort"}), self.p.hear("abort abort abort"))

    def test_check_fire_and_terminate_stop_the_attack(self):
        self.p.event("defending", {})
        for call, word in (("Hog 11, check fire, check fire", "check fire"), ("Hog 11, terminate", "terminate")):
            for _ in range(10):
                a = self.p.hear(call)
                self.assertIn(("send", {"t": "cas_cmd", "cmd": "abort"}), a)
                self.assertIn(f"Hog 11, {word}, copy.", says(a))

    def test_sometimes_too_busy_to_answer(self):
        self.p.event("defending", {})
        out = [self.p.hear("Hog 11, say status") for _ in range(60)]
        logs = [p["ev"] for acts in out for k, p in acts if k == "log"]
        self.assertIn("busy", logs)
        self.assertIn("missed_call", logs)

    def test_comes_down_with_a_remark_once(self):
        self.p.event("defending", {})
        self.c.t = 13
        self.assertTrue(says(self.p.event("defend_over", {})))
        self.c.t = 40
        self.assertEqual(says(self.p.tick()), [])        # still wound up
        self.c.t = 200
        self.assertEqual(len(says(self.p.tick())), 1)    # calmed down: one dry remark
        self.c.t = 300
        self.assertEqual(says(self.p.tick()), [])

    def test_taking_fire_not_every_burst(self):
        a1 = self.p.event("taking_fire", {"where": "the treeline north of the target"})
        self.c.t = 3
        a2 = self.p.event("taking_fire", {"where": "the treeline north of the target"})
        self.assertTrue(says(a1))
        self.assertEqual(says(a2), [])

    def test_checks_in_with_arma_clock_once(self):
        p = brain.Pilot(seed=1, mistake_level=0)
        a = says(p.event("station", {"now": "1450", "until": "1530"}))
        self.assertEqual(len(a), 1)
        self.assertIn("on station until 1530, ready for tasking.", a[0])
        self.assertNotIn("play", a[0])
        self.assertEqual(says(p.event("station", {"until": "1530"})), [])

    def test_say_status(self):
        self.assertEqual(says(self.p.hear("Hog 11, Anvil, say status")), ["Hog 11, holding, ready for tasking."])
        self.p.event("defending", {})
        self.p.variety = False   # no random missed calls for this check
        self.assertEqual(says(self.p.hear("Hog 11, say status")), ["Hog 11, defending, stand by."])

    def test_defend_over_drops_to_tense(self):
        self.p.event("defending", {})
        self.c.t = 5
        self.p.event("defend_over", {})
        self.assertAlmostEqual(self.p.stress_level(), 0.75)

    def test_hit_engine_fire_betty(self):
        self.p.event("hit", {"engine": "left"})
        self.assertIn("fire_left", self.p.voice_ctx()["betty"])

    def test_plain_mode_unchanged(self):
        p = brain.Pilot(seed=1, mistake_level=0)
        self.assertEqual(says(p.event("defending", {})), ["Hog 11, defending, off."])


try:
    import numpy as np
    import radio_fx as fx
except ImportError:  # numpy/scipy not installed: skip the audio tests
    fx = None


class FakeVoice:
    """stands in for Piper: a voiced buzz as long as the text"""
    sr = 22050

    def synth(self, text, length_scale=1.0, noise_scale=0.667, noise_w=0.8):
        n = int(0.06 * len(text) * length_scale * self.sr)
        t = np.arange(n) / self.sr
        return (0.4 * np.sign(np.sin(2 * np.pi * 110 * t)) * np.hanning(n)).astype(np.float32)


@unittest.skipIf(fx is None, "numpy/scipy not installed")
class TestRender(unittest.TestCase):
    def test_calm_and_panic_render_clean(self):
        r = fx.Radio(FakeVoice(), seed=1, betty=FakeVoice())
        for s, ctx in ((0.0, {}), (0.5, {"sig": 0.4}),
                       (1.0, {"defending": True, "betty": ["warning"], "sig": 0.2})):
            a = r.render("Hog one one, defending! Flares, flares! Breaking left!", s, ctx)
            self.assertTrue(np.all(np.isfinite(a)))
            self.assertLessEqual(float(np.abs(a).max()), 1.0)
            self.assertGreater(len(a), FakeVoice.sr)

    def test_own_betty_clip_is_used(self):
        import tempfile
        import wave
        d = tempfile.mkdtemp()
        with wave.open(os.path.join(d, "warning.wav"), "wb") as w:
            w.setnchannels(2); w.setsampwidth(2); w.setframerate(44100)
            w.writeframes((np.tile(np.sin(np.arange(44100) / 10.0)[:, None], (1, 2)) * 9000).astype(np.int16).tobytes())
        r = fx.Radio(FakeVoice(), seed=1, betty_dir=d)        # no generated Betty voice at all
        self.assertIsNotNone(r._clip("warning"))
        self.assertIsNone(r._clip("bingo"))
        self.assertEqual(len(r.betty("warning")), FakeVoice.sr)  # 1 s at 44.1 kHz -> 1 s here
        a = r.render("Hog one one, defending!", 1.0, {"defending": True, "betty": ["warning"]})
        self.assertTrue(np.all(np.isfinite(a)))

    def test_stress_makes_him_faster(self):
        r = fx.Radio(FakeVoice(), seed=2, mask=False, cockpit=False, radio=False)
        calm = r.render("Hog one one, in from the east. Wings level.", 0.0)
        r2 = fx.Radio(FakeVoice(), seed=2, mask=False, cockpit=False, radio=False)
        fast = r2.render("Hog one one, in from the east. Wings level.", 0.9)
        speech = lambda a: int((np.abs(a) > 0.05).sum())  # noqa: E731
        self.assertLess(speech(fast), speech(calm))


if __name__ == "__main__":
    unittest.main()

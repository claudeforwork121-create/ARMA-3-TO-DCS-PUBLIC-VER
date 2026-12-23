"""ISR operator parser.  python -m unittest discover tests -v"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import isr  # noqa: E402
import brain  # noqa: E402

KNOWN_TO_EXTENSION = {"cas_task", "cas_cmd", "isr_task"}   # extension/src/cas.rs KNOWN


class TestISR(unittest.TestCase):
    def test_launch_and_orbit(self):
        t, r = isr.parse("Overlord, launch")
        self.assertEqual(t, {"t": "isr_task", "cmd": "launch"})
        t, r = isr.parse("Overlord, orbit grid one two three four five six, radius 1500, angels 5")
        self.assertEqual(t["cmd"], "orbit")
        self.assertEqual(t["grid"]["digits"], "123456")
        self.assertEqual(t["radius"], 1500)
        self.assertEqual(t["alt"], 1524)

    def test_trp_and_me(self):
        t, _ = isr.parse("Overlord, slew TRP 3")
        self.assertEqual(t["grid"], {"trp": "3"})
        # the radius as people say it, not only "radius N"; a height still needs angels / feet
        self.assertEqual(isr.parse("orbit 500 meters")[0]["radius"], 500)
        self.assertEqual(isr.parse("orbit my position, 2 k")[0]["radius"], 2000)
        self.assertNotIn("radius", isr.parse("orbit my position, angels 5")[0])
        for grid in ("37M LM 123 456", "33K VB 123 456", "38T LM 123 456"):   # zones ending in M or K aren't metres / km
            self.assertNotIn("radius", isr.parse(f"orbit grid {grid}")[0], grid)
        self.assertEqual(isr.parse("orbit grid 37M LM 123 456, 800 meters")[0]["radius"], 800)
        # "eyes on" / "look at" a grid points the sensor like "slew"
        for words in ("eyes on grid 38T LM 123 456", "look at grid 38T LM 123 456"):
            self.assertEqual(isr.parse(words)[0]["cmd"], "slew", words)
        t, _ = isr.parse("orbit my position")
        self.assertIn("jtac", t["grid"])

    def test_laser_words(self):
        for word, cmd in (("sparkle", "sparkle"), ("snake", "snake"), ("stop", "stop"), ("track the truck", "track"),
                          ("BDA", "bda"), ("RTB", "rtb")):
            t, _ = isr.parse(f"Overlord, {word}")
            self.assertEqual(t["cmd"], cmd, word)

    def test_unclear(self):
        t, r = isr.parse("Overlord, how's the weather")
        self.assertIsNone(t)
        self.assertIn("say again", r)
        t, r = isr.parse("slew to the left a bit")
        self.assertIsNone(t)

    def test_events(self):
        self.assertIn("ScanEagle up", isr.event_words("up", {"model": "ScanEagle", "range_km": 40, "minutes": 90}))
        self.assertIn("on station until 1630", isr.event_words("up", {"model": "ScanEagle", "range_km": 40, "until": "1630"}))
        self.assertNotIn("play", isr.event_words("up", {"model": "ScanEagle", "range_km": 40, "minutes": 90}))
        self.assertIn("2 vehicles", isr.event_words("bda", {"vehicles_destroyed": 2, "dead": 3, "enemy_moving": 1}))
        self.assertIn("unable", isr.event_words("cant", {"why": "out of range"}))
        self.assertIsNone(isr.event_words("nonsense", {}))

    def test_brain_messages_are_known_to_extension(self):
        p = brain.Pilot(mistake_level=0, seed=1, clock=lambda: 0.0)
        sent = []
        for text in ("Hog 11, Anvil, type 2 control, nine-line follows. IP Alpha, heading 270, offset left, 6.2, "
                     "2100 feet, truck, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north. "
                     "Final attack heading 240 to 300.", "readback correct", "abort abort abort"):
            sent += [x for k, x in p.hear(text) if k == "send"]
        self.assertTrue(sent)
        for m in sent:
            self.assertIn(m["t"], KNOWN_TO_EXTENSION)


if __name__ == "__main__":
    unittest.main()

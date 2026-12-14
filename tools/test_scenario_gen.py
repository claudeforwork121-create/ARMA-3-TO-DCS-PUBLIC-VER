"""Tests for scenario_gen.py and ops_graphics.py.  python3 -m unittest test_scenario_gen -v"""
import json
import os
import tempfile
import unittest

import ops_graphics as og
import scenario_gen as sg


class OpsGraphics(unittest.TestCase):
    def test_keypad(self):
        self.assertEqual(og.keypad_of(10, 3990), "A1-1")        # NW corner of A1
        self.assertEqual(og.keypad_of(3990, 10), "A1-9")        # SE corner of A1
        self.assertEqual(og.keypad_of(8000 + 2000, 8000 + 2000), "C3-5")
        self.assertEqual(og.keypad_of(-1, 5), "outside")

    def test_points_and_formats(self):
        pts = [og.enrich(p, None) for p in og.build_points()]
        self.assertEqual(len([p for p in pts if p["kind"] == "IP"]), 8)
        self.assertEqual(len([p for p in pts if p["kind"] == "TRP"]), 9)
        for p in pts:
            if p["kind"] in ("CP", "IP"):
                self.assertFalse(p["in_arma"], p["name"])
            self.assertTrue(p["mgrs"].startswith("38T M"), p["mgrs"])
        trp5 = [p for p in pts if p["name"] == "TRP 05"][0]
        self.assertEqual(trp5["mgrs"], "38T MM 26600 48400")

    def test_ddm_rollover(self):
        self.assertEqual(og.ddm(41.99999999, "N", "S", 2), "N42 00.000")


class Scenario(unittest.TestCase):
    def test_deterministic(self):
        a = sg.build("mission", 3, 123)
        b = sg.build("mission", 3, 123)
        self.assertEqual(json.dumps(a, sort_keys=True), json.dumps(b, sort_keys=True))
        c = sg.build("mission", 3, 124)
        self.assertNotEqual(json.dumps(a, sort_keys=True), json.dumps(c, sort_keys=True))

    def test_all_modes_all_difficulties(self):
        for mode in sg.MODES:
            for d in range(6):
                for seed in (1, 2, 3):
                    S = sg.build(mode, d, seed)
                    j = (S["jtac"]["x"], S["jtac"]["y"])
                    self.assertTrue(sg.inside(j, 299), (mode, d, seed, j))
                    for t in S["targets"]:
                        self.assertTrue(sg.inside((t["x"], t["y"]), sg.MARGIN - 1), (mode, t))
                    code = S["laser_code"]
                    s = str(code)
                    self.assertTrue(1511 <= code <= 1788 and s[1] in "567" and s[2] in "12345678" and s[3] in "12345678", code)
                    types = [i["type"] for i in S["injects"]]
                    self.assertEqual(len(types), len(set(types)))
                    for i in S["injects"]:
                        self.assertLessEqual(i["t_min"], S["time_limit_min"])

    def test_mode_distances(self):
        S = sg.build("cas_tic", 4, 9)
        t = S["targets"][0]
        self.assertLess(sg.dist((t["x"], t["y"]), (S["jtac"]["x"], S["jtac"]["y"])), 360)
        S = sg.build("cas_dry", 0, 9)
        t = S["targets"][0]
        self.assertGreater(sg.dist((t["x"], t["y"]), (S["jtac"]["x"], S["jtac"]["y"])), 2700)

    def test_night_and_moon(self):
        S = sg.build("cas_night", 4, 5)
        self.assertTrue(S["night"])
        self.assertLess(S["moon_illum"], 0.3)
        self.assertIn(S["date"][3], (21, 22, 23, 0, 1, 2))

    def test_threat_mode_has_ad(self):
        S = sg.build("cas_threat", 2, 1)
        self.assertEqual([a["tier"] for a in S["ad"]], ["manpads", "aaa", "shorad"])

    def test_no_air_modes(self):
        for mode in ("range", "killhouse", "urban_clear"):
            S = sg.build(mode, 5, 3, injects_on=True)
            self.assertTrue(S["no_air"])
            for i in S["injects"]:
                self.assertNotIn(i["type"], ("laser_fail", "jet_hit", "rtb", "ir_decoy"))

    def test_sqf_literal(self):
        self.assertEqual(sg.to_sqf({"a": [1, True, 'x"y']}), 'createHashMapFromArray [["a", [1, true, "x""y"]]]')

    def test_files(self):
        with tempfile.TemporaryDirectory() as d:
            folder = sg.generate("cas_laser", 1, 42, d)
            for f in ("scenario_data.sqf", "card_jtac.md", "card_pilot.md", "answer_key.json"):
                self.assertTrue(os.path.exists(os.path.join(folder, f)), f)
            with open(os.path.join(folder, "scenario_data.sqf"), encoding="utf-8") as fh:
                src = fh.read()
            self.assertEqual(src.count("["), src.count("]"))
            with open(os.path.join(folder, "card_jtac.md"), encoding="utf-8") as fh:
                card = fh.read()
            S = json.load(open(os.path.join(folder, "answer_key.json"), encoding="utf-8"))
            self.assertIn(str(S["laser_code"]), card)
            # the JTAC card must not give exact target coordinates
            for t in S["targets"]:
                self.assertNotIn(sg.mgrs_of((t["x"], t["y"])), card)


if __name__ == "__main__":
    unittest.main()

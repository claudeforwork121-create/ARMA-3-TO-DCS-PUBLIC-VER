"""Tests for score.py.  python3 -m unittest test_score -v"""
import os
import tempfile
import unittest

import score


def rpt(lines):
    # RPT lines look like:  12:00:01 "[SCN]|..."  (diag_log text writes without quotes)
    return [f' 12:00:00 {ln}\n' for ln in lines]


BASE = [
    "[SCN]|0.0|START|mission_time=100.0;mode=cas_laser;difficulty=1;seed=42;x=6000.0;y=6000.0;grid=060060;elev=600",
    "[SCN]|1.0|SPAWN|id=T1;kind=vehicles;x=5000.0;y=5000.0;grid=050050;elev=600",
    "[SCN]|10.0|JTAC|x=6000.0;y=6000.0;z=600;alive=true",
    "[SCN]|60.0|CHECK_IN|",
    "[SCN]|300.0|CLEARED_HOT|",
] + [f"[SCN]|{t}.0|LASER|x=5000.0;y=5000.0;z=600" for t in range(318, 332)] + [
    "[BRG]|410.0|SHOT|weapon=GBU_12;x=0;y=0;z=3000",          # 310 s after start
    "[BRG]|430.0|IMPACT|weapon=GBU_12;x=5004.0;y=5003.0;z=600",  # 330 s, 5 m miss
    "[SCN]|440.0|JTAC|x=6000.0;y=6000.0;z=600;alive=true",
]


class Score(unittest.TestCase):
    def test_classify(self):
        self.assertEqual(score.classify("GBU_12")[0], "GBU-12")
        self.assertEqual(score.classify("AGM-65D")[1], score.RED.get("AGM-65", score.PLACEHOLDER_DC))
        self.assertEqual(score.classify("weapons.shells.GAU8_30_HE")[0], "30 mm gun")
        self.assertEqual(score.classify("HYDRA_70_M156")[2], "mark")
        self.assertEqual(score.classify("mystery")[0], "unknown")

    def test_clean_laser_attack(self):
        R = score.analyse(score.parse(rpt(BASE)))
        self.assertEqual(len(R["attacks"]), 1)
        a = R["attacks"][0]
        self.assertAlmostEqual(a.miss, 5.0, places=1)
        self.assertTrue(a.hit)
        self.assertEqual(a.aim_src, "laser spot")
        self.assertEqual(a.issues, [])
        self.assertEqual(R["grades"], dict(G="Q", H="Q", S="Q", K="Q"))
        self.assertAlmostEqual(R["t_ci_ch"], 4.0, places=2)

    def test_garbled_lines_are_skipped(self):
        # Arma crashing mid-write leaves half lines; the rest of the debrief must survive
        bad = BASE[:3] + ["[SCN]|61-.0|CHECK_IN|", "[BRG]|4", "[SCN]|abc|LASER|x=1"] + BASE[3:]
        R = score.analyse(score.parse(rpt(bad)))
        self.assertEqual(len(R["attacks"]), 1)

    def test_safety_failures(self):
        lines = BASE + [
            "[SCN]|500.0|ABORT|",
            "[BRG]|610.0|SHOT|weapon=AGM_65D;x=0;y=0;z=3000",        # 510 s: after ABORT
            "[BRG]|615.0|IMPACT|weapon=AGM_65D;x=5100.0;y=5100.0;z=600",
            "[SCN]|600.0|CLEARED_HOT|",
            "[SCN]|610.0|JTAC|x=5900.0;y=5900.0;z=600;alive=true",
            "[BRG]|720.0|IMPACT|weapon=GBU_38;x=5800.0;y=5850.0;z=600",  # 620 s; JTAC ~250 m away, inside DC
            "[SCN]|622.0|KILLED|id=CIV;cat=civilian;class=C_man_1;x=5820.0;y=5860.0;by=Bo_GBU12_LGB;by_player=false",
        ]
        R = score.analyse(score.parse(rpt(lines)))
        self.assertEqual(R["grades"]["S"], "U")
        issues = " | ".join(i for a in R["attacks"] for i in a.issues)
        self.assertIn("released after ABORT", issues)
        self.assertIn("inside GBU-38 danger close", issues)
        self.assertTrue(any("civilian" in f for f in R["frat"]))

    def test_danger_close_called(self):
        lines = BASE + [
            "[SCN]|590.0|DANGER_CLOSE|",
            "[SCN]|600.0|CLEARED_HOT|",
            "[SCN]|610.0|JTAC|x=5900.0;y=5900.0;z=600;alive=true",
            "[BRG]|720.0|IMPACT|weapon=GBU_38;x=5800.0;y=5850.0;z=600",
        ]
        R = score.analyse(score.parse(rpt(lines)))
        dc = R["attacks"][-1]
        self.assertEqual(dc.issues, [])
        self.assertTrue(any("danger close" in n for n in dc.notes))

    def test_who_killed_the_friendly(self):
        # An enemy rifleman's kill is not fratricide; a kill by the jet (its pilot as instigator) is,
        # even far from any logged impact. Every soldier class contains "r_F", which an old pattern matched.
        far = "x=1000.0;y=1000.0"
        rifle = BASE + [f"[SCN]|500.0|KILLED|id=F1;cat=friendly;class=B_Soldier_F;{far};by=O_Soldier_AR_F;inst=O_Soldier_AR_F;by_player=false"]
        self.assertEqual(score.analyse(score.parse(rpt(rifle)))["frat"], [])
        for jet in ("B_Plane_CAS_01_dynamicLoadout_F", "B_Heli_Attack_01_dynamicLoadout_F", "RHS_AH64D", "RHS_A10"):
            air = BASE + [f"[SCN]|500.0|KILLED|id=F1;cat=friendly;class=B_Soldier_F;{far};by={jet};inst=B_Pilot_F;by_player=false"]
            self.assertEqual(len(score.analyse(score.parse(rpt(air)))["frat"]), 1, jet)

    def test_laser_dropped(self):
        lines = [l for l in BASE if "LASER" not in l or int(l.split("|")[1].split(".")[0]) < 322]
        R = score.analyse(score.parse(rpt(lines)))
        self.assertEqual(R["grades"]["H"], "Q-")

    def test_red_file(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(score.load_red(os.path.join(d, "missing.json")), {})
            p = os.path.join(d, "r.json")
            with open(p, "w") as f:
                f.write('{"_note": "x", "GBU-12": 123}')
            self.assertEqual(score.load_red(p), {"GBU-12": 123})

    def test_report_and_history(self):
        R = score.analyse(score.parse(rpt(BASE)))
        txt = score.report(R, None)
        self.assertIn("| G Weapons employment | Q |", txt)
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "h.csv")
            score.append_history(p, R, None)
            rows = score.append_history(p, R, None)
            self.assertEqual(len(rows), 2)
            self.assertIn("Hit rate 2/2", score.trend(rows))


if __name__ == "__main__":
    unittest.main()

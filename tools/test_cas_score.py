"""python3 -m unittest test_cas_score -v"""
import unittest

import cas_score

RPT = """
 0:01:02 [CAS]|2.00|INIT|ext=0.1.0;start=ok: AI CAS link on udp 49510;aircraft=RHS_A10
 0:02:00 [CAS]|60.00|PUSH|hdg=270;kind=lgb;mark=laser;code=1688
 0:02:01 [CAS]|61.00|EVENT|ev=in;hdg=270
 0:02:10 [CAS]|70.00|CMD|cmd=cleared_hot;state=RUN
 0:02:40 [CAS]|100.00|RELEASE|kind=lgb;err_m=3;spot=true
 0:03:00 [CAS]|120.00|IMPACT|miss_m=4;friendly_m=900;kind=lgb
 0:04:00 [CAS]|200.00|PUSH|hdg=180;kind=bomb;mark=;code=0
 0:04:40 [CAS]|240.00|DRY|cleared=false;dry=false
 0:05:00 [ISR]|300.00|up|tier=2;model=Shadow;class=B_UAV_02_dynamicLoadout_F;range_km=60;minutes=90
 0:06:00 [ISR]|360.00|bda|vehicles_destroyed=1;dead=0;enemy_moving=2
""".splitlines()

VOICE = ['[CAS] {"ev": "mistake", "t": 50.0, "type": "grid_digit", "caught": true, "secs": 6.5}',
         '[CAS] {"ev": "mistake", "t": 150.0, "type": "laser_code", "caught": false, "secs": 2.0}',
         '[CAS] {"ev": "fumble", "t": 70.0, "kind": "cleared_hot", "heard": "clear hot"}',
         '[CAS] {"ev": "talk_on", "t": 40.0, "op": "slew_dir"}']


class T(unittest.TestCase):
    def test_debrief(self):
        R = cas_score.analyse(cas_score.parse_rpt(RPT), cas_score.parse_voice(VOICE))
        self.assertEqual((R["pushes"], R["ins"], len(R["releases"]), R["dry"]), (2, 1, 1, 1))
        self.assertEqual(R["release_without_clearance"], 0)
        self.assertEqual(R["hit_rate"], 1.0)
        self.assertEqual((R["caught"], R["missed"], R["avg_catch_s"]), (1, 1, 6.5))
        self.assertTrue(R["safe"])
        txt = cas_score.report(R)
        self.assertIn("Shadow (tier 2)", txt)
        self.assertIn("laser_code: **missed**", txt)
        self.assertEqual((R["fumbles"], R["talk_ons"]), (1, 1))

    def test_garbled_lines_are_skipped(self):
        bad = RPT + [" 0:07:00 [CAS]|1..0|PUSH|hdg=1", " 0:07:01 [CAS]|.|PUSH|", " 0:07:02 [ISR]|x|bda|"]
        R = cas_score.analyse(cas_score.parse_rpt(bad), cas_score.parse_voice(VOICE))
        self.assertEqual(R["pushes"], 2)

    def test_release_without_clearance_fails(self):
        bad = [" [CAS]|1.00|PUSH|hdg=1", " [CAS]|2.00|RELEASE|kind=bomb",
               " [CAS]|9.00|IMPACT|miss_m=50;friendly_m=200;kind=bomb"]
        R = cas_score.analyse(cas_score.parse_rpt(bad), [])
        self.assertEqual(R["release_without_clearance"], 1)
        self.assertFalse(R["safe"])
        self.assertIn("without cleared hot", cas_score.report(R))


if __name__ == "__main__":
    unittest.main()

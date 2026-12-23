"""Other DCS aircraft drawn in Arma: prediction and helicopter detection, from bridge_init.sqf, in SQF-VM.
    python3 test_air.py       needs `sqfvm` (dev/build_sqfvm.sh)"""
import os, re, unittest
import test_ride_laser as t


def run(calls):
    body = t.fn_src("bridge_fnc_isRotary") + "\n" + t.fn_src("bridge_fnc_airPredict") + "\n" + \
        "\n".join(f'diag_log format ["R%1", str ({c})];' for c in calls)
    import subprocess, tempfile
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        open(p, "w").write(body)
        r = subprocess.run([t.VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=120)
    rows = re.findall(r"R(\[.*\]|true|false)", r.stdout + r.stderr)
    assert len(rows) == len(calls), (r.stdout + r.stderr)[-2000:]
    return [eval(x.replace("true", "True").replace("false", "False")) for x in rows]


@unittest.skipUnless(t.VM, "sqfvm not found")
class Air(unittest.TestCase):
    def test_rotary(self):
        self.assertEqual(run(['["OH58D"] call bridge_fnc_isRotary', '["AH-64D_BLK_II"] call bridge_fnc_isRotary',
                              '["Mi-8MT"] call bridge_fnc_isRotary', '["A-10C_2"] call bridge_fnc_isRotary',
                              '["FA-18C_hornet"] call bridge_fnc_isRotary']), [True, True, True, False, False])

    def test_predict(self):
        e = '[2, "HAWG 12", "A-10C_2", 1000, 2000, 3000, 90, [100, 0, -5], 10]'
        got = run([f"[{e}, 10] call bridge_fnc_airPredict", f"[{e}, 11.5] call bridge_fnc_airPredict",
                   f"[{e}, 30] call bridge_fnc_airPredict", f"[{e}, 5] call bridge_fnc_airPredict"])
        self.assertEqual(got[0], [[1000, 2000, 3000], 90])
        self.assertEqual(got[1], [[1150, 2000, 2992.5], 90])
        self.assertEqual(got[2], [[1200, 2000, 2990], 90], "carried at most 2 s")
        self.assertEqual(got[3], [[1000, 2000, 3000], 90], "an update from the future isn't carried backwards")


if __name__ == "__main__":
    unittest.main()

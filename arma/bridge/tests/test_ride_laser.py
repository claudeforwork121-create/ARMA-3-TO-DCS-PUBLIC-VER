"""Ride-along states and the laser safety zone, from bridge_init.sqf as written, in SQF-VM.

    python3 test_ride_laser.py       needs `sqfvm` on PATH or in $SQFVM (dev/build_sqfvm.sh)
"""
import os, re, shutil, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
VM = os.environ.get("SQFVM") or shutil.which("sqfvm") or ("/tmp/sqfvm/build/sqfvm" if os.path.exists("/tmp/sqfvm/build/sqfvm") else None)


def fn_src(name):
    with open(os.path.join(HERE, "..", "bridge_init.sqf"), encoding="utf-8") as f:
        src = f.read()
    m = re.search(name + r" = \{.*?\n\};", src, re.S)
    assert m, name + " not found in bridge_init.sqf"
    return re.sub(r"//[^\n]*", "", m.group(0))


def run(calls):
    body = fn_src("bridge_fnc_rideState") + "\n" + fn_src("bridge_fnc_laserZone") + "\n" + \
        "\n".join(f'diag_log format ["R%1", str ({c})];' for c in calls)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=120)
    out = r.stdout + r.stderr
    rows = re.findall(r"R(\[.*\]|\"[^\"]*\")", out)
    assert len(rows) == len(calls), out[-3000:]
    return [eval(x.replace('""', '"')) for x in rows]


@unittest.skipUnless(VM, "sqfvm not found")
class RideAndLaser(unittest.TestCase):
    def test_ride_states(self):
        got = run([
            "[0.2, 0.1, 0.1] call bridge_fnc_rideState",    # on the ground, still
            "[0.2, 3, 0.1] call bridge_fnc_rideState",      # skids down but sliding: not landed
            "[1.0, 0, 0.1] call bridge_fnc_rideState",      # low hover: doors open
            "[1.6, 0, 0.1] call bridge_fnc_rideState",      # above 1.5 m: in the air
            "[60, 40, 0.1] call bridge_fnc_rideState",
            "[60, 40, 10.5] call bridge_fnc_rideState",     # DCS silent past ride_hold_s
            "[60, 40, 5, 0.5, 1.5, 4] call bridge_fnc_rideState",
        ])
        self.assertEqual(got, ["landed", "low", "low", "air", "air", "lost", "lost"])

    def test_laser_zone(self):
        # target at the origin, designator 1 km north. Aircraft north of the target = along the laser line.
        got = run([
            "[[0,0],[0,1000],[0,8000]] call bridge_fnc_laserZone",          # straight down the line
            "[[0,0],[0,1000],[1000,8000]] call bridge_fnc_laserZone",       # ~7 deg off: still inside the 10 deg fan
            "[[0,0],[0,1000],[3000,8000]] call bridge_fnc_laserZone",       # ~20 deg: attack zone
            "[[0,0],[0,1000],[8000,0]] call bridge_fnc_laserZone",          # 90 deg: outside the 60 deg zone
            "[[0,0],[0,1000],[0,-8000]] call bridge_fnc_laserZone",         # from the far side
            "[[0,0],[0,1000],[-1000,8000]] call bridge_fnc_laserZone",      # the other side of the line
            "[[100,100],[100,1100],[100,9100,500]] call bridge_fnc_laserZone",  # anywhere on the map, 3-D positions
        ])
        self.assertEqual([z for _, z in got], ["safety", "safety", "attack", "outside", "outside", "safety", "safety"])
        self.assertAlmostEqual(got[0][0], 0, places=3)
        self.assertAlmostEqual(got[1][0], 7.125, places=2)
        self.assertAlmostEqual(got[3][0], 90, places=3)
        self.assertAlmostEqual(got[4][0], 180, places=3)
        self.assertAlmostEqual(got[5][0], got[1][0], places=6)


if __name__ == "__main__":
    unittest.main()

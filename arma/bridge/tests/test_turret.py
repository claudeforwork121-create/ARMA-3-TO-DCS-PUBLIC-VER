"""Run the turret-gun part of bridge_strike.sqf (barrel direction, round flight) in SQF-VM.

    python3 test_turret.py            needs `sqfvm` on PATH or in $SQFVM (github.com/SQFvm/runtime)

The world is flat ground at 100 m ASL. bridge_fnc_orient is taken from bridge_init.sqf as written;
the ammo's airFriction comes from T_af instead of the game config.
"""
import math, os, re, shutil, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
VM = os.environ.get("SQFVM") or shutil.which("sqfvm")

STUB = r"""
T_af = { if (_this == "drag") then { -0.0005 } else { 0 } };
T_tia = {
    params ["_a", "_b"];
    if ((_a select 2) >= 100 && { (_b select 2) < 100 }) then {
        private _f = ((_a select 2) - 100) / ((_a select 2) - (_b select 2));
        [(_a select 0) + ((_b select 0) - (_a select 0)) * _f, (_a select 1) + ((_b select 1) - (_a select 1)) * _f, 100]
    } else { [0, 0, 0] }
};
"""


def orient_src():
    with open(os.path.join(HERE, "..", "bridge_init.sqf"), encoding="utf-8") as f:
        src = f.read()
    m = re.search(r"bridge_fnc_orient = \{.*?\n\};", src, re.S)
    assert m, "bridge_fnc_orient not found in bridge_init.sqf"
    return m.group(0)


def turret_src():
    with open(os.path.join(HERE, "..", "bridge_strike.sqf"), encoding="utf-8") as f:
        src = f.read()
    src = src[src.index("bridge_fnc_turretDir = {"):]
    src = re.sub(r"//[^\n]*", "", src)
    for a, b in ((r'getNumber \(configFile >> "CfgAmmo" >> _ammo >> "airFriction"\)', "(_ammo call T_af)"),
                 (r"terrainIntersectAtASL (\[[^\]]*\])", r"(\1 call T_tia)")):
        src, n = re.subn(a, b, src)
        assert n, a
    return src


def run(calls):
    body = STUB + orient_src() + "\n" + turret_src() + "\n" + "\n".join(f'diag_log format ["R%1", str ({c})];' for c in calls)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    rows = re.findall(r"R(\[.*\])", out)
    assert len(rows) == len(calls), out[-3000:]
    return [eval(x) for x in rows]


def close(a, b, tol=1e-3):
    return all(abs(x - y) < tol for x, y in zip(a, b))


@unittest.skipUnless(VM, "sqfvm not found")
class Turret(unittest.TestCase):
    def test_barrel_direction(self):
        s30, c30 = math.sin(math.radians(30)), math.cos(math.radians(30))
        rows = run([
            "[0, 0, 0, 0, 0] call bridge_fnc_turretDir",      # nose north, gun forward: north
            "[0, 0, 0, 90, 0] call bridge_fnc_turretDir",     # gun 90 right: east
            "[90, 0, 0, 0, 0] call bridge_fnc_turretDir",     # nose east: east
            "[0, 0, 0, -86, 0] call bridge_fnc_turretDir",    # left stop
            "[0, 0, 0, 0, -60] call bridge_fnc_turretDir",    # full down
            "[0, 10, 0, 0, -60] call bridge_fnc_turretDir",   # nose up 10: 50 below the horizon
            "[0, 0, 30, 90, 0] call bridge_fnc_turretDir",    # banked right 30, gun right: east and down
        ])
        north, right, east, left, down, pitched, banked = rows
        self.assertTrue(close(north, [0, 1, 0]), north)
        self.assertTrue(close(right, [1, 0, 0]), right)
        self.assertTrue(close(east, [1, 0, 0]), east)
        self.assertTrue(close(left, [-math.sin(math.radians(86)), math.cos(math.radians(86)), 0]), left)
        self.assertTrue(close(down, [0, 0.5, -c30]), down)
        self.assertAlmostEqual(math.degrees(math.asin(pitched[2])), -50, places=2)
        self.assertTrue(close(banked, [c30, 0, -s30]), banked)

    def test_centred_turret_is_the_nose_gun(self):
        # The A-10's gun fires along the nose (bridge_fnc_orient's dir); the Apache's turret centred must
        # give exactly that line, at any attitude, so both gun paths share one definition of "forward".
        atts = [(0, 0, 0), (37, -12, 25), (250, 8, -40), (90, -60, 0)]
        rows = run([f"[[{h}, {p}, {b}] call bridge_fnc_orient select 0, [{h}, {p}, {b}, 0, 0] call bridge_fnc_turretDir]" for h, p, b in atts])
        for (nose, tur), att in zip(rows, atts):
            self.assertTrue(close(nose, tur, 1e-4), (att, nose, tur))

    def test_round_flight(self):
        rows = run([
            "[[0, 0, 600], [0, 0, -1], 805] call bridge_fnc_gunPath",                          # straight down
            "[[0, 0, 145], [0, 1, 0], 800] call bridge_fnc_gunPath",                           # level from 45 m
            "[[0, 0, 145], [0, 1, 0], 800, [0, 50, 0]] call bridge_fnc_gunPath",               # same, helicopter at 50 m/s
            "[[0, 0, 145], [0, 1, 0], 800, [0, 0, 0], 'drag'] call bridge_fnc_gunPath",        # same, with drag
            "[[0, 0, 145], [0, 0.7071, 0.7071], 800] call bridge_fnc_gunPath",                 # into the sky
        ])
        vert, level, moving, drag, sky = rows
        self.assertTrue(close(vert[0], [0, 0, 100], 0.01), vert)
        self.assertAlmostEqual(vert[2], 500 / 805, delta=0.01)
        t = math.sqrt(2 * 45 / 9.81)                                   # 3.03 s to fall 45 m
        self.assertAlmostEqual(level[0][1], 800 * t, delta=800 * t * 0.02)
        self.assertAlmostEqual(level[2], t, delta=0.06)
        self.assertLess(level[1][2], 0)                                # coming down at impact
        self.assertAlmostEqual(moving[0][1] - level[0][1], 50 * t, delta=10)
        self.assertLess(drag[0][1], level[0][1] * 0.8)                 # drag shortens it a lot over 2 km
        self.assertLess(math.hypot(*drag[1]), 800)                     # and slows the round
        self.assertEqual(sky, [])                                       # no ground within 6 s: nothing placed


if __name__ == "__main__":
    unittest.main()

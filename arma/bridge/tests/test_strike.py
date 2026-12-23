"""Run bridge_strike.sqf's line-following in SQF-VM against a small made-up world.

    python3 test_strike.py            needs `sqfvm` on PATH or in $SQFVM (github.com/SQFvm/runtime)

The world commands the script asks Arma for (terrain height, line hits) are swapped for the stubs
below: ground at 100 m, and a 10 x 10 x 7 m house centred on x=1000, y=1000.
"""
import os, re, shutil, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
VM = os.environ.get("SQFVM") or shutil.which("sqfvm")

STUB = r"""
T_hill = false;
T_ground = { 100 };
T_perp = { params ["_a", "_b"]; [(_a select 1)*(_b select 2)-(_a select 2)*(_b select 1), (_a select 2)*(_b select 0)-(_a select 0)*(_b select 2), (_a select 0)*(_b select 1)-(_a select 1)*(_b select 0)] };
T_len = { sqrt (((_this select 0)^2) + ((_this select 1)^2) + ((_this select 2)^2)) };
T_norm = { private _l = _this call T_len; [(_this select 0)/_l, (_this select 1)/_l, (_this select 2)/_l] };
T_add = { params ["_a", "_b"]; [(_a select 0)+(_b select 0), (_a select 1)+(_b select 1), (_a select 2)+(_b select 2)] };
T_sub = { params ["_a", "_b"]; [(_a select 0)-(_b select 0), (_a select 1)-(_b select 1), (_a select 2)-(_b select 2)] };
T_mul = { params ["_a", "_k"]; [(_a select 0)*_k, (_a select 1)*_k, (_a select 2)*_k] };
T_hillhit = { params ["_a", "_b"]; T_hill && { (_a select 1) < 900 } };
T_hits = {
    params ["_a", "_b"];
    private _out = [];
    private _n = 20000;
    for "_i" from 0 to _n do {
        private _f = _i / _n;
        private _px = (_a select 0) + ((_b select 0) - (_a select 0)) * _f;
        private _py = (_a select 1) + ((_b select 1) - (_a select 1)) * _f;
        private _pz = (_a select 2) + ((_b select 2) - (_a select 2)) * _f;
        if (_out isEqualTo []) then {
            if (_pz <= 100) then { _out = [[[_px, _py, _pz], [0,0,1], "ground", "ground"]]; };
            if (abs (_px - 1000) <= 5 && abs (_py - 1000) <= 5 && _pz > 100 && _pz <= 107) then { _out = [[[_px, _py, _pz], [0,0,1], "house", "house"]]; };
        };
    };
    _out
};
"""


def translate(src):
    """Swap the engine commands for stub calls; everything else runs as written."""
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = re.sub(r"//[^\n]*", "", src)
    src = src[:src.index("bridge_fnc_strike = {")]                       # the part that spawns ammo needs the game
    for a, b in ((r"lineIntersectsSurfaces (\[[^;]*\]);", r"(\1 call T_hits);"),
                 (r"getTerrainHeightASL (_p|_hit)", r"(\1 call T_ground)"),
                 (r"terrainIntersectASL (\[[^\]]*\])", r"(\1 call T_hillhit)"),
                 (r"isNull _o\b", "false"), (r"objNull", '"none"')):
        src, n = re.subn(a, b, src)
        assert n, a
    return src


def run(calls):
    with open(os.path.join(HERE, "..", "bridge_strike.sqf"), encoding="utf-8") as f:
        src = translate(f.read())
    body = STUB + src + "\n" + "\n".join(f'diag_log format ["R%1", str ({c})];' for c in calls)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    rows = re.findall(r"R(\[\[.*\])", out)
    assert len(rows) == len(calls), out[-3000:]
    return [eval(x) for x in rows]


@unittest.skipUnless(VM, "sqfvm not found")
class Strike(unittest.TestCase):
    def test_lines(self):
        import math
        c, s = 300 * math.cos(math.radians(15)), -300 * math.sin(math.radians(15))
        past = 1000 + 4.5 / math.tan(math.radians(15))
        calls = [
            f"[1000, {past}, 0, [0, {c}, {s}]] call bridge_fnc_strikeLine",        # aimed 4.5 m up at centre: south wall
            "[1000, 1000, 0, [0, 0, -200]] call bridge_fnc_strikeLine",            # vertical: roof
            f"[1200, 1000, 0, [0, {c}, {s}]] call bridge_fnc_strikeLine",          # open ground: where DCS said
            "[1000, 1000] call bridge_fnc_strikeLine",                             # old script, no velocity: straight down
            "[1000, 994, 3, [0, 300, 0]] call bridge_fnc_strikeLine",              # dead level into the wall
            "[1200, 1000, 0, [0, 300, 0]] call bridge_fnc_strikeLine",             # dead level over open ground
            f"[1200, 1000, 0, [0, {c}, {s}], [2, 0]] call bridge_fnc_strikeLine",  # moved 2 m sideways
            f"[1200, 1000, 8, [0, {c}, {s}]] call bridge_fnc_strikeLine",          # hit a DCS building Arma lacks
        ]
        wall, roof, ground, old, level, skim, side, above = run(calls)
        self.assertEqual(wall[2], "house")
        self.assertAlmostEqual(wall[0][1], 995, delta=0.1)
        self.assertAlmostEqual(wall[3], 4.5 + 5 * math.tan(math.radians(15)), delta=0.1)
        for r in (roof, old):
            self.assertEqual(r[2], "house")
            self.assertAlmostEqual(r[3], 7, delta=0.1)
        self.assertAlmostEqual(ground[0][0], 1200, delta=0.1)
        self.assertAlmostEqual(ground[0][1], 1000, delta=0.1)
        self.assertEqual(level[2], "house")
        self.assertTrue(2.5 < level[3] < 3.5, level)
        self.assertAlmostEqual(skim[0][1], 1000, delta=1)
        self.assertAlmostEqual(side[0][0], 1202, delta=0.1)
        self.assertAlmostEqual(above[0][1], 1000 + 8 / math.tan(math.radians(15)), delta=0.2)

    def test_hill_shortens_the_run_up(self):
        import math
        c, s = 300 * math.cos(math.radians(5)), -300 * math.sin(math.radians(5))
        r, = run([f"(call {{ T_hill = true; [1200, 1000, 0, [0, {c}, {s}]] call bridge_fnc_strikeLine }})"])
        self.assertAlmostEqual(r[0][1], 1000, delta=1)


if __name__ == "__main__":
    unittest.main()

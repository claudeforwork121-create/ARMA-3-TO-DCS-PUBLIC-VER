"""Run the pure helpers of bridge_vis.sqf (sound file names, flight extrapolation, sound delay,
clock direction, hit kinds) in SQF-VM.

    python3 test_vis.py            needs `sqfvm` on PATH or in $SQFVM (github.com/SQFvm/runtime)
"""
import os, re, shutil, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
VM = os.environ.get("SQFVM") or shutil.which("sqfvm")


def helpers():
    with open(os.path.join(HERE, "..", "bridge_vis.sqf"), encoding="utf-8") as f:
        src = f.read()
    a = src.index("// ------------------------------------------------------------------ pure helpers")
    b = src.index("// ------------------------------------------------------------------ sounds (needs the game)")
    return re.sub(r"//[^\n]*", "", src[a:b])


def run(calls):
    body = helpers() + "\n" + "\n".join(f'diag_log format ["R%1", str ({c})];' for c in calls)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    rows = re.findall(r"R(.*)", out)
    assert len(rows) == len(calls), out[-3000:]
    return [eval(x.replace("\\", "\\\\").replace("true", "True").replace("false", "False")) for x in rows]


@unittest.skipUnless(VM, "sqfvm not found")
class Vis(unittest.TestCase):
    def test_sound_and_model_names(self):
        rows = run([
            r'["\A3\Sounds_F\weapons\Rockets\rocket_fly_1"] call bridge_fnc_sndFile',
            r'[["rhsusf\addons\rhsusf_sounds\m230.wss", 1, 1, 1500]] call bridge_fnc_sndFile',
            '[[]] call bridge_fnc_sndFile',
            '[""] call bridge_fnc_sndFile',
            r'[["a3\x\shot.ogg", 1]] call bridge_fnc_sndFile',
            r'["\A3\Weapons_F\Ammo\Missile_AT_03_fly_F"] call bridge_fnc_modelFile',
            r'["a3\w\m.p3d"] call bridge_fnc_modelFile',
            '[""] call bridge_fnc_modelFile',
        ])
        self.assertEqual(rows, [
            "A3\\Sounds_F\\weapons\\Rockets\\rocket_fly_1.wss",      # leading \ off, extension on
            "rhsusf\\addons\\rhsusf_sounds\\m230.wss",
            "", "",
            "a3\\x\\shot.ogg",
            "A3\\Weapons_F\\Ammo\\Missile_AT_03_fly_F.p3d",
            "a3\\w\\m.p3d",
            "",
        ])

    def test_flight_between_updates(self):
        rows = run([
            "[[0, 0, 500], [100, 0, -50], 0.1, 'missile'] call bridge_fnc_visExtrap",
            "[[0, 0, 500], [100, 0, 0], 0.4, 'bomb'] call bridge_fnc_visExtrap",
            "[[0, 0, 500], [100, 0, -50], 3, 'missile'] call bridge_fnc_visExtrap",     # lost track: at most 0.5 s ahead
            "[[0, 0, 500], [100, 0, -50], -1, 'missile'] call bridge_fnc_visExtrap",
        ])
        for got, want in zip(rows, [[10, 0, 495], [40, 0, 500 - 4.9 * 0.16], [50, 0, 475], [0, 0, 500]]):
            self.assertTrue(all(abs(a - b) < 1e-3 for a, b in zip(got, want)), (got, want))

    def test_sound_delay_and_clock(self):
        rows = run([
            "[3430, 100, 100] call bridge_fnc_sndWait",      # 3.43 km: 10 s
            "[3430, 100, 104] call bridge_fnc_sndWait",      # 4 s already gone (slow lookup): 6 s left
            "[100, 100, 104] call bridge_fnc_sndWait",       # already due: now
            "[0] call bridge_fnc_clock", "[10] call bridge_fnc_clock", "[90] call bridge_fnc_clock",
            "[130] call bridge_fnc_clock", "[350] call bridge_fnc_clock", "[-90] call bridge_fnc_clock", "[725] call bridge_fnc_clock",
        ])
        self.assertAlmostEqual(rows[0], 10, places=3)
        self.assertAlmostEqual(rows[1], 6, places=3)
        self.assertEqual(rows[2], 0)
        self.assertEqual(rows[3:], [12, 12, 3, 4, 12, 9, 12])

    def test_hit_description(self):
        rows = run([
            "['shotBullet'] call bridge_fnc_hitKind", "['ShotMissile'] call bridge_fnc_hitKind",
            "['shotRocket'] call bridge_fnc_hitKind", "['shotShell'] call bridge_fnc_hitKind", "['shotDeploy'] call bridge_fnc_hitKind",
            "[[1.5, 4, -0.5]] call bridge_fnc_modelToBody",   # worldToModel: right 1.5, forward 4, down 0.5
        ])
        self.assertEqual(rows[:5], ["bullet", "missile", "rocket", "shell", "other"])
        self.assertEqual(rows[5], [4, 1.5, -0.5])


    def test_clock_fit(self):
        rows = run([
            "[1e9, 0, 10.05, 0, 10.05] call bridge_fnc_clockFit",        # first update, 50 ms after DCS t=0: offset 10.05
            "[10.05, 10.05, 10.20, 0.10, 10.20] call bridge_fnc_clockFit",  # 50 ms late this time: offset kept (+creep), age 0.05
            "[10.05, 10.05, 10.12, 0.10, 10.15] call bridge_fnc_clockFit",  # early one lowers it; asked 30 ms later
        ])
        self.assertAlmostEqual(rows[0][0], 10.05, places=6); self.assertAlmostEqual(rows[0][1], 0, places=6)
        self.assertAlmostEqual(rows[1][0], 10.0503, places=4); self.assertAlmostEqual(rows[1][1], 0.0497, places=4)
        self.assertAlmostEqual(rows[2][0], 10.02, places=4); self.assertAlmostEqual(rows[2][1], 0.03, places=4)

    def test_hover_is_smooth(self):
        # A helicopter hovering and rocking +/-3 degrees twice a second, with updates arriving 20 times a
        # second but up to 30 ms early or late. Drawn at 60 frames a second, raw vs smoothed attitude.
        sim = r"""
            private _dt = 1 / 60;
            private _k = 1 - exp (-_dt / 0.06);
            private _raw = [0, 1, 0]; private _sm = [[0, 1, 0], [0, 0, 1]];
            private _next = 0; private _stepsRaw = []; private _stepsSm = []; private _lag = [];
            private _seed = 7;
            for "_f" from 0 to 599 do {
                private _t = _f * _dt;
                if (_t >= _next) then {
                    _seed = (_seed * 1103515245 + 12345) % 2147483648;
                    _next = _next + 0.05 + ((_seed / 2147483648) - 0.5) * 0.06;
                    private _a = 3 * sin (360 * 2 * _t);
                    _raw = [sin _a, cos _a, 0];
                };
                private _prevRaw = _raw;
                private _prevSm = _sm select 0;
                _sm = [_sm select 0, _sm select 1, _raw, [0, 0, 1], _k] call bridge_fnc_smoothAxes;
                if (_f > 0) then {
                    _stepsSm pushBack (acos (((_sm select 0) vectorDotProduct _prevSm) min 1));
                };
                private _truth = 3 * sin (360 * 2 * _t);
                _lag pushBack (abs (_truth - (asin ((_sm select 0) select 0))));
                _stepsRaw pushBack _prevRaw;
            };
            private _rawSteps = [];
            for "_i" from 1 to (count _stepsRaw - 1) do { _rawSteps pushBack (acos (((_stepsRaw select _i) vectorDotProduct (_stepsRaw select (_i - 1))) min 1)); };
            [selectMax _rawSteps, selectMax _stepsSm, selectMax _lag, abs (((_sm select 1) vectorDotProduct (_sm select 0)))]
        """
        raw_step, sm_step, err, ortho = run([f"(call {{ {sim} }})"])[0]
        self.assertGreater(raw_step, 0.8)          # raw: jumps of about a degree between some frames
        self.assertLess(sm_step, raw_step / 3)     # smoothed: much smaller per-frame steps
        self.assertLess(err, 2.5)                  # and it still follows the real rocking
        self.assertLess(ortho, 1e-6)               # dir and up stay at right angles


    def test_unit_due(self):
        rows = run([
            "[[0,0,0], 90, 10, [0.3,0.2,0], 95, 11] call bridge_fnc_unitDue",     # small move, small turn, recent: no
            "[[0,0,0], 90, 10, [0.6,0,0], 90, 11] call bridge_fnc_unitDue",       # moved 0.6 m: yes
            "[[0,0,0], 355, 10, [0,0,0], 8, 11] call bridge_fnc_unitDue",         # turned 13 degrees across north: yes
            "[[0,0,0], 355, 10, [0,0,0], 2, 11] call bridge_fnc_unitDue",         # 7 degrees across north: no
            "[[0,0,0], 90, 10, [0,0,0], 90, 13.5] call bridge_fnc_unitDue",       # still, but 3.5 s since last: yes (keepalive)
        ])
        self.assertEqual(rows, [False, True, True, False, True])


if __name__ == "__main__":
    unittest.main()

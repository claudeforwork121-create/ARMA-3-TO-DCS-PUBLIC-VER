"""AI CAS pilot stores in SQF-VM: the loadout per campaign step, counting, and the Winchester calls.

    python3 test_stores.py            needs `sqfvm` on PATH or in $SQFVM (dev/build_sqfvm.sh)

The pylon and rearm functions need the game (aircraft, spawn), so they are cut out; the counting runs as written.
"""
import os, re, shutil, subprocess, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
VM = os.environ.get("SQFVM") or shutil.which("sqfvm")


def source():
    with open(os.path.join(HERE, "..", "ai_cas_init.sqf"), encoding="utf-8") as f:
        src = f.read()
    cfg = src[src.index("    aicas_cfg = createHashMapFromArray ["):src.index("aicas_log = {")]
    cfg = cfg[:cfg.rindex("};")]
    block = src[src.index("aicas_fnc_loadout = {"):src.index("aicas_fnc_spawn = {")]
    for name in ("aicas_fnc_pylons", "aicas_fnc_rearm"):          # need the game
        a = block.index(name + " = {"); b = block.index("\n};\n", a) + 4
        block = block[:a] + block[b:]
    block = re.sub(r"//[^\n]*", "", block)
    for a, b in ((r"if \(!isNull aicas_plane\) then \{[^}]*\};", ""),
                 (r"\[\] spawn \{ sleep 8; call aicas_fnc_rearm \}", "T_rearm = true")):
        block, n = re.subn(a, b, block)
        assert n, a
    return cfg, block


STUB = r"""
T_sent = []; T_rearm = false;
aicas_log = {};
aicas_fnc_send = { T_sent pushBack [_this select 0, _this select 1] };
"""


def run(setup, calls):
    cfg, block = source()
    lines = []
    for c in calls:                       # "statements; expr": run the statements, then log the expression
        pre, _, expr = c.rpartition("; ")
        lines.append((pre + ";\n" if pre else "") + f'diag_log format ["R%1", str ({expr})];')
    body = STUB + cfg + "\n" + block + "\n" + setup + "\n" + "\n".join(lines)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        with open(p, "w") as f:
            f.write(body)
        r = subprocess.run([VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    rows = re.findall(r'\[DIAG_LOG\] R(.+?)\s*$', out, flags=re.M)
    assert len(rows) == len(calls), out[-3000:]
    return rows


@unittest.skipUnless(VM, "sqfvm not found")
class Stores(unittest.TestCase):
    def test_loadout_per_step(self):
        rows = run("", [
            '[(call aicas_fnc_loadout) get "gun", (call aicas_fnc_loadout) get "lgb", (call aicas_fnc_loadout) get "bomb"]',
            'aicas_allowed = ["gun"]; [(call aicas_fnc_loadout) get "gun", (call aicas_fnc_loadout) get "lgb", (call aicas_fnc_loadout) get "bomb"]',
            'aicas_allowed = ["lgb", "gun"]; [(call aicas_fnc_loadout) get "gun", (call aicas_fnc_loadout) get "lgb", (call aicas_fnc_loadout) get "bomb"]',
            'aicas_allowed = ["gun", "lgb", "bomb"]; [(call aicas_fnc_loadout) get "gun", (call aicas_fnc_loadout) get "lgb", (call aicas_fnc_loadout) get "bomb"]',
            'aicas_allowed = []; [(call aicas_fnc_loadout) get "gun", (call aicas_fnc_loadout) get "lgb", (call aicas_fnc_loadout) get "bomb"]',
        ])
        self.assertEqual(rows, ["[8,4,6]", "[8,0,0]", "[8,4,0]", "[8,4,6]", "[0,0,0]"])

    def test_expend_and_winchester(self):
        setup = ('aicas_allowed = ["gun", "lgb"]; aicas_stores = call aicas_fnc_loadout; '
                 'aicas_pylonMap = [[3, "lgb", 1], [4, "lgb", 1], [8, "lgb", 1], [9, "lgb", 1]];')
        rows = run(setup, [
            '["lgb"] call aicas_fnc_expend; ["lgb"] call aicas_fnc_expend; ["lgb"] call aicas_fnc_expend; count T_sent',
            '["lgb"] call aicas_fnc_expend; T_sent select 0 select 0',
            '(T_sent select 0 select 1) select 1',                       # ["left", "gun"]
            'aicas_pylonMap apply { _x select 2 }',
            'T_rearm',
            'for "_i" from 1 to 8 do { ["gun"] call aicas_fnc_expend }; T_rearm',
            '(T_sent select 1 select 1) select 2',                       # ["all", true]
        ])
        self.assertEqual(rows[0], "0")                                   # no call until the last GBU
        self.assertEqual(rows[1], '"winchester"')
        self.assertEqual(rows[2], '["left","gun"]')
        self.assertEqual(rows[3], "[0,0,0,0]")                          # every pylon emptied
        self.assertEqual(rows[4], "false")
        self.assertEqual(rows[5], "true")                                # out of everything: rearm
        self.assertEqual(rows[6], '["all",true]')


if __name__ == "__main__":
    unittest.main()

"""ROVER frames put together from the DLL's pieces, from bridge_rover.sqf, in SQF-VM.
    python3 test_rover.py       needs `sqfvm` (dev/build_sqfvm.sh)"""
import os, re, subprocess, tempfile, unittest
import test_ride_laser as t

SRC = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bridge_rover.sqf")).read()


def piece_fn():
    m = re.search(r"bridge_roverBuf = \[-1, 0, 0, 0, \[\]\];.*?\nbridge_fnc_roverPiece = \{.*?\n\};", SRC, re.S)
    a = re.search(r"\nbridge_fnc_roverAim = \{.*?\n\};", SRC, re.S)
    return m.group(0) + a.group(0)


def run(calls):
    body = piece_fn() + "\n" + "\n".join(f'diag_log format ["R%1", str ({c})];' for c in calls)
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "t.sqf")
        open(p, "w").write(body)
        r = subprocess.run([t.VM, "--automated", "--no-execute-print", "--input-sqf", p], capture_output=True, text=True, timeout=120)
    rows = re.findall(r'R(\[.*\])', r.stdout + r.stderr)
    assert len(rows) == len(calls), (r.stdout + r.stderr)[-2000:]
    return [eval(x) for x in rows]


@unittest.skipUnless(t.VM, "sqfvm not found")
class Rover(unittest.TestCase):
    def test_pieces_in_any_order(self):
        got = run(['[[5,1,3,320,240,"BB"]] call bridge_fnc_roverPiece', '[[5,0,3,320,240,"AA"]] call bridge_fnc_roverPiece',
                   '[[5,2,3,320,240,"CC"]] call bridge_fnc_roverPiece'])
        self.assertEqual(got, [[], [], [5, 320, 240, "AABBCC"]])

    def test_a_newer_frame_drops_the_unfinished_one(self):
        got = run(['[[5,0,2,320,240,"AA"]] call bridge_fnc_roverPiece', '[[6,0,1,320,240,"ZZ"]] call bridge_fnc_roverPiece',
                   '[[5,1,2,320,240,"BB"]] call bridge_fnc_roverPiece'])
        self.assertEqual(got[1], [6, 320, 240, "ZZ"])
        self.assertEqual(got[2], [], "frame 5 lost its first piece when 6 came")

    def test_junk(self):
        got = run(['[[1,3,2,1,1,"AA"]] call bridge_fnc_roverPiece', '[[1,0,0,1,1,"AA"]] call bridge_fnc_roverPiece',
                   '[[1,0,1,1,1,""]] call bridge_fnc_roverPiece', '[[]] call bridge_fnc_roverPiece'])
        self.assertEqual(got, [[], [], [], []])


@unittest.skipUnless(t.VM, "sqfvm not found")
class CtabAim(unittest.TestCase):
    def test_sight_point_when_there_is_one(self):
        self.assertEqual(run(['[[100,200,1500], 90, [900,250,40]] call bridge_fnc_roverAim']), [[900, 250, 40]])

    def test_otherwise_30_degrees_below_the_nose(self):
        (x, y, z), = run(['[[0,0,2000], 90, []] call bridge_fnc_roverAim'])
        self.assertAlmostEqual(x, 2598.08, places=1)    # 3 km out, heading east
        self.assertAlmostEqual(y, 0, places=3)
        self.assertAlmostEqual(z, 500, places=3)        # 1.5 km below the jet


if __name__ == "__main__":
    unittest.main()

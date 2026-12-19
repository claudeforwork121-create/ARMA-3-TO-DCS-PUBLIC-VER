"""Tests for bridge_transform.py and calibrate.py.  Run:  python -m unittest test_transform -v

Reference UTM values were generated with pyproj (EPSG:4326 -> EPSG:32638). If pyproj
is installed, an extra randomized comparison runs too.
"""
import csv
import io
import json
import math
import os
import random
import sys
import tempfile
import unittest
from contextlib import redirect_stdout

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bridge_transform as bt  # noqa: E402
import calibrate  # noqa: E402

# (lat, lon, easting, northing) zone 38N, from pyproj
REFERENCE = [
    (41.985, 44.115, 426688.8824753931, 4648489.553546209),
    (42.5, 43.0, 335664.7662851926, 4707231.214974218),
    (41.2, 46.0, 583847.3683362014, 4561441.339258447),
    (43.3, 42.0, 256661.19054441544, 4798501.303278661),
]

GORI = (41.985, 44.115)


def _read_json(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


class TestUTM(unittest.TestCase):
    def test_reference_points(self):
        for lat, lon, e, n in REFERENCE:
            e2, n2 = bt.ll_to_utm(lat, lon, 38)
            self.assertAlmostEqual(e2, e, delta=0.001)
            self.assertAlmostEqual(n2, n, delta=0.001)

    def test_round_trip(self):
        rnd = random.Random(2)
        for _ in range(2000):
            lat, lon = rnd.uniform(40, 44), rnd.uniform(41, 47)
            e, n = bt.ll_to_utm(lat, lon, 38)
            la, lo = bt.utm_to_ll(e, n, 38)
            self.assertLess(abs(la - lat) * 111000, 0.001)
            self.assertLess(abs(lo - lon) * 111000 * math.cos(math.radians(lat)), 0.001)

    def test_zone(self):
        self.assertEqual(bt.utm_zone_for(44.115), 38)

    @unittest.skipUnless(__import__("importlib").util.find_spec("pyproj"), "pyproj not installed")
    def test_against_pyproj(self):
        from pyproj import Transformer
        tr = Transformer.from_crs("EPSG:4326", "EPSG:32638", always_xy=True)
        rnd = random.Random(3)
        for _ in range(5000):
            lat, lon = rnd.uniform(38, 46), rnd.uniform(42, 48)
            e, n = tr.transform(lon, lat)
            e2, n2 = bt.ll_to_utm(lat, lon, 38)
            self.assertLess(math.hypot(e2 - e, n2 - n), 0.001)


def _distort(u, v, scale_ppm=300.0, rot_deg=0.05, shift=(12.0, -7.0)):
    s = 1 + scale_ppm * 1e-6
    r = math.radians(rot_deg)
    return (s * (math.cos(r) * u - math.sin(r) * v) + shift[0],
            s * (math.sin(r) * u + math.cos(r) * v) + shift[1])


class TestFits(unittest.TestCase):
    def setUp(self):
        rnd = random.Random(4)
        self.src = [(rnd.uniform(0, 16000), rnd.uniform(0, 16000)) for _ in range(15)]

    def test_affine_recovers_exact(self):
        truth = ((1.0003, -0.0008, 12.0), (0.0009, 0.9995, -7.0))
        dst = [bt.apply_affine(truth, *p) for p in self.src]
        m = bt.fit_affine(self.src, dst)
        for row_m, row_t in zip(m, truth):
            for a, b in zip(row_m, row_t):
                self.assertAlmostEqual(a, b, places=7)

    def test_similarity_recovers(self):
        dst = [_distort(*p) for p in self.src]
        m = bt.fit_similarity(self.src, dst)
        for s, d in zip(self.src, dst):
            x, y = bt.apply_affine(m, *s)
            self.assertLess(math.hypot(x - d[0], y - d[1]), 1e-6)

    def test_translation(self):
        dst = [(u + 5, v - 3) for u, v in self.src]
        m = bt.fit_translation(self.src, dst)
        self.assertAlmostEqual(m[0][2], 5)
        self.assertAlmostEqual(m[1][2], -3)

    def test_inverse(self):
        m = ((1.0003, -0.0008, 12.0), (0.0009, 0.9995, -7.0))
        inv = bt.invert_affine(m)
        for p in self.src:
            q = bt.apply_affine(inv, *bt.apply_affine(m, *p))
            self.assertLess(math.hypot(q[0] - p[0], q[1] - p[1]), 1e-6)

    def test_collinear_rejected(self):
        line = [(i * 100.0, i * 100.0) for i in range(5)]
        with self.assertRaises(ValueError):
            bt.fit_affine(line, line)


class TestTransform(unittest.TestCase):
    def test_json_round_trip_and_inverse(self):
        z, oe, on = bt.box_origin(*GORI, 16000)
        t = bt.Transform(z, oe, on, model="affine", affine=((1.0003, -0.0008, 12.0), (0.0009, 0.9995, -7.0)))
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "t.json")
            t.save(p)
            t2 = bt.Transform.load(p)
        x, y = t2.dcs_to_arma(*GORI)
        self.assertTrue(0 < x < 16100 and 0 < y < 16100, (x, y))
        lat, lon = t2.arma_to_dcs(x, y)
        self.assertLess(abs(lat - GORI[0]) * 111000, 0.001)
        self.assertLess(abs(lon - GORI[1]) * 83000, 0.001)

    def test_box_origin_centres_point(self):
        z, oe, on = bt.box_origin(*GORI, 16000)
        e, n = bt.ll_to_utm(*GORI, z)
        self.assertEqual(z, 38)
        self.assertTrue(7900 <= e - oe <= 8100 and 7900 <= n - on <= 8100)
        self.assertEqual(oe % 100, 0)


class TestParseAngle(unittest.TestCase):
    def test_formats(self):
        cases = {
            "41.9852": 41.9852,
            "-44.5": -44.5,
            "N41°59'07.2\"": 41 + 59 / 60 + 7.2 / 3600,
            "41 59 07.2 N": 41 + 59 / 60 + 7.2 / 3600,
            "E 44°06'44.6\"": 44 + 6 / 60 + 44.6 / 3600,
            "41:59:07.2": 41 + 59 / 60 + 7.2 / 3600,
            "N 41°59.120'": 41 + 59.12 / 60,
            "W 3°30'": -3.5,
        }
        for text, want in cases.items():
            self.assertAlmostEqual(calibrate.parse_angle(text), want, places=7, msg=text)


class TestCalibrateEndToEnd(unittest.TestCase):
    """Synthetic landmarks: real-world UTM, distorted like a DCS map might be, plus noise
    and one bad landmark. The fit must pass and flag the bad one."""

    def test_fit_flow(self):
        rnd = random.Random(5)
        with tempfile.TemporaryDirectory() as d:
            tj = os.path.join(d, "transform.json")
            lm = os.path.join(d, "landmarks.csv")
            with redirect_stdout(io.StringIO()):
                calibrate.main(["origin", "--lat", str(GORI[0]), "--lon", str(GORI[1]), "--out", tj])
            base = bt.Transform.load(tj)

            rows = []
            for i in range(14):
                u, v = rnd.uniform(500, 15500), rnd.uniform(500, 15500)
                lat, lon = bt.utm_to_ll(u + base.origin_e, v + base.origin_n, 38)
                x, y = _distort(u, v)
                x += rnd.gauss(0, 1.0)
                y += rnd.gauss(0, 1.0)
                if i == 7:
                    x += 25  # a misidentified landmark
                rows.append([f"lm{i}", f"{lat:.7f}", f"{lon:.7f}", f"{x:.2f}", f"{y:.2f}",
                             f"{500 + i:.0f}", f"{502 + i:.0f}", "y", ""])
            with open(lm, "w", newline="", encoding="utf-8") as fh:
                fh.write("# comment line\n")
                w = csv.writer(fh)
                w.writerow(["name", "lat", "lon", "arma_x", "arma_y", "dcs_ground_m", "arma_ground_m", "use", "notes"])
                w.writerows(rows)

            out = io.StringIO()
            with redirect_stdout(out):
                calibrate.main(["fit", "--landmarks", lm, "--transform", tj])
            text = out.getvalue()
            self.assertIn("lm7", text)
            flagged = [l for l in text.splitlines() if "<- check" in l]
            self.assertEqual(len(flagged), 1, text)
            self.assertTrue(flagged[0].startswith("lm7"), text)

            fitted = _read_json(tj)
            self.assertEqual(fitted["model"], "affine")
            self.assertEqual(fitted["fit"]["n"], 14)
            self.assertAlmostEqual(fitted["fit"]["height_mean_diff_m"], 2.0)

            # Exclude the bad landmark and refit: should pass comfortably
            rows[7][7] = "n"
            with open(lm, "w", newline="", encoding="utf-8") as fh:
                w = csv.writer(fh)
                w.writerow(["name", "lat", "lon", "arma_x", "arma_y", "dcs_ground_m", "arma_ground_m", "use", "notes"])
                w.writerows(rows)
            out = io.StringIO()
            with redirect_stdout(out):
                calibrate.main(["fit", "--landmarks", lm, "--transform", tj])
            self.assertIn("PASS", out.getvalue())
            fitted = _read_json(tj)
            self.assertLess(fitted["fit"]["rms_m"], 2.0)
            self.assertAlmostEqual(fitted["fit"]["scale_ppm"], 300, delta=60)

    def _fit(self, rows, *extra):
        """Write rows to a landmarks file next to a fresh Gori transform and run fit."""
        d = tempfile.mkdtemp()
        tj, lm = os.path.join(d, "transform.json"), os.path.join(d, "landmarks.csv")
        with redirect_stdout(io.StringIO()):
            calibrate.main(["origin", "--lat", str(GORI[0]), "--lon", str(GORI[1]), "--out", tj])
        base = bt.Transform.load(tj)
        with open(lm, "w", newline="", encoding="utf-8") as fh:
            w = csv.writer(fh)
            w.writerow(["name", "lat", "lon", "arma_x", "arma_y", "dcs_ground_m", "arma_ground_m", "use", "notes"])
            for i, (u, v, dx, dy) in enumerate(rows):
                lat, lon = bt.utm_to_ll(u + base.origin_e, v + base.origin_n, 38)
                x, y = _distort(u, v)
                w.writerow([f"lm{i}", f"{lat:.7f}", f"{lon:.7f}", f"{x + dx:.2f}", f"{y + dy:.2f}", "", "", "y", ""])
        out = io.StringIO()
        try:
            with redirect_stdout(out):
                calibrate.main(["fit", "--landmarks", lm, "--transform", tj, *extra])
        except SystemExit as e:
            out.write(f"\nEXIT {e}")
        return out.getvalue(), _read_json(tj)

    def test_landmarks_in_a_line_do_not_squash_the_map(self):
        # six points along one straight road, with the noise real measurements have
        rnd = random.Random(1)
        rows = [(2000 + 2000 * i, 3000 + 1500 * i, rnd.gauss(0, 1), rnd.gauss(0, 1)) for i in range(6)]
        text, fitted = self._fit(rows)
        self.assertIn("nearly in a line", text)
        self.assertEqual(fitted["model"], "similarity")
        self.assertLess(abs(fitted["fit"]["scale_ppm"]), 2000)
        text, _ = self._fit(rows, "--model", "affine")
        self.assertIn("EXIT", text)

    def test_one_landmark_is_not_a_pass(self):
        text, _ = self._fit([(8000, 8000, 0, 0)])
        self.assertIn("NOT CHECKED", text)
        self.assertNotIn(": PASS", text)

    def test_mistyped_landmark_fails_and_is_not_written(self):
        rnd = random.Random(3)
        rows = [(rnd.uniform(500, 15500), rnd.uniform(500, 15500), 0, 0) for _ in range(6)]
        rows[2] = (rows[2][0], rows[2][1], 10000, 0)   # arma_x typed with an extra digit's worth
        text, fitted = self._fit(rows)
        self.assertIn("FAIL", text)
        self.assertIn("Not written", text)
        self.assertEqual(fitted["model"], "identity")     # the old transform is still there


if __name__ == "__main__":
    unittest.main()

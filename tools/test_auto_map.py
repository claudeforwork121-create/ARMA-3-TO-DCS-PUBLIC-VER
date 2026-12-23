"""python3 -m unittest test_auto_map"""
import json, math, os, tempfile, unittest
import auto_map as am
import bridge_transform as bt


class AutoMap(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.tf = os.path.join(self.d, "transform.json")

    def test_config_matches_the_transform_frame(self):
        rc = am.main(["config", "--lat", "41.985", "--lon", "44.115", "--name", "gori_dcs", "--transform", self.tf,
                      "--out", os.path.join(self.d, "m.grma3m")])
        self.assertEqual(rc, 0)
        cfg = json.load(open(os.path.join(self.d, "m.grma3m")))
        t = bt.Transform.load(self.tf)
        self.assertEqual((cfg["GridSize"], cfg["GridCellSize"]), (4096, 4.0))
        self.assertIsNone(cfg["Center"])
        lat, lon = map(float, cfg["SouthWest"].split(","))
        # GameRealisticMap turns the SW corner back into UTM: it must land on transform.json's origin
        e, n = bt.ll_to_utm(lat, lon, t.utm_zone)
        self.assertLess(abs(e - t.origin_e), 0.001)
        self.assertLess(abs(n - t.origin_n), 0.001)
        # and the box centre is where we asked
        clat, clon = t.arma_to_dcs(16384 / 2, 16384 / 2)
        self.assertLess(abs(clat - 41.985), 0.002)

    def test_config_refuses_bad_grids_and_names(self):
        out = os.path.join(self.d, "x.grma3m")
        self.assertEqual(am.main(["config", "--lat", "41.9", "--lon", "44.1", "--name", "ok", "--grid", "3000", "--out", out]), 1)
        self.assertEqual(am.main(["config", "--lat", "41.9", "--lon", "44.1", "--name", "9bad-name", "--out", out]), 1)
        self.assertFalse(os.path.exists(out))

    def _scene(self, shift, size=2000.0, step=4.0):
        """A DCS dump whose roads sit `shift` m off the real ones, plus the real roads as OSM."""
        am.main(["config", "--lat", "41.985", "--lon", "44.115", "--name", "t", "--transform", self.tf, "--out", os.path.join(self.d, "m.grma3m")])
        t = bt.Transform.load(self.tf)
        lines = [((100, 0), (100, size)), ((0, 700), (size, 700)), ((0, 0), (size, size * 0.6)),
                 ((1500, 0), (900, size)), ((0, 1600), (size, 1450))]
        n = int(size / step) + 1
        grid = [[1] * n for _ in range(n)]
        for (x0, y0), (x1, y1) in lines:
            k = int(math.hypot(x1 - x0, y1 - y0) / 1.0)
            for i in range(k + 1):
                x = x0 + (x1 - x0) * i / k + shift[0]
                y = y0 + (y1 - y0) * i / k + shift[1]
                c, r = int(round(x / step)), int(round(y / step))
                if 0 <= c < n and 0 <= r < n:
                    grid[n - 1 - r][c] = 4
        dump = os.path.join(self.d, "dump")
        os.makedirs(dump)
        with open(os.path.join(dump, "surface.asc"), "w") as f:
            f.write(f"ncols {n}\nnrows {n}\nxllcenter 0\nyllcenter 0\ncellsize {step}\nNODATA_value -9999\n")
            for row in grid:
                f.write(" ".join(map(str, row)) + "\n")
        with open(os.path.join(dump, "control.csv"), "w") as f:
            f.write("# test\nname,lat,lon,arma_x,arma_y,dcs_ground_m,arma_ground_m,use\n")
            for i in range(5):
                for j in range(5):
                    x, y = size * j / 4, size * i / 4
                    la, lo = bt.utm_to_ll(t.origin_e + x, t.origin_n + y, t.utm_zone)
                    f.write(f"cp_{i}_{j},{la:.9f},{lo:.9f},{x},{y},500,,y\n")
        osm = {"elements": [{"type": "way", "tags": {"highway": "primary"},
                             "geometry": [dict(zip(("lat", "lon"), bt.utm_to_ll(t.origin_e + x, t.origin_n + y, t.utm_zone))) for x, y in ln]}
                            for ln in lines]}
        osm["elements"].append({"type": "way", "tags": {"building": "yes"}, "geometry": osm["elements"][0]["geometry"]})
        op = os.path.join(self.d, "osm.json")
        json.dump(osm, open(op, "w"))
        return dump, op

    def test_align_finds_the_shift(self):
        dump, op = self._scene((12.0, -7.0))
        self.assertEqual(am.main(["align", "--transform", self.tf, "--dump", dump, "--osm", op]), 0)
        t = bt.Transform.load(self.tf)
        sx, sy = t.fit["auto_map"]["shift_m"]
        self.assertLessEqual(abs(sx - 12), 2.0)
        self.assertLessEqual(abs(sy + 7), 2.0)
        self.assertGreater(t.fit["auto_map"]["overlap_after"], t.fit["auto_map"]["overlap_before"])
        # a DCS position on a DCS road now lands on the real road in Arma
        t0 = bt.Transform(utm_zone=t.utm_zone, origin_e=t.origin_e, origin_n=t.origin_n)
        la, lo = t0.arma_to_dcs(100 + 12, 900 - 7)      # DCS's copy of the x=100 road
        x, y = t.dcs_to_arma(la, lo)
        self.assertLess(abs(x - 100), 2.0)
        self.assertLess(abs(y - 900), 2.0)

    def test_align_no_shift(self):
        dump, op = self._scene((0.0, 0.0))
        am.main(["align", "--transform", self.tf, "--dump", dump, "--osm", op])
        sx, sy = bt.Transform.load(self.tf).fit["auto_map"]["shift_m"]
        self.assertLessEqual(abs(sx), 2.0)
        self.assertLessEqual(abs(sy), 2.0)

    def test_align_refuses_with_no_roads(self):
        dump, op = self._scene((0.0, 0.0))
        json.dump({"elements": []}, open(op, "w"))
        self.assertEqual(am.main(["align", "--transform", self.tf, "--dump", dump, "--osm", op]), 1)

    def test_overpass_query_covers_the_box(self):
        t = bt.Transform(utm_zone=38, origin_e=418600, origin_n=4640400)
        q = am.overpass_query(t, 16000)
        self.assertIn('way["highway"]', q)
        self.assertIn("out geom", q)


if __name__ == "__main__":
    unittest.main()

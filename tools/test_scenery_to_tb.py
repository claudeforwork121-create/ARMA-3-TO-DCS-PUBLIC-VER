"""python3 -m unittest test_scenery_to_tb"""
import json, os, tempfile, unittest
import scenery_to_tb as s

MAP = {"types": {"house 1": "exact.p3d"}, "contains": {"wall": "wall.p3d"},
       "by_size": [{"model": "big.p3d", "len": 20, "wid": 15}, {"model": "small.p3d", "len": 10, "wid": 8}]}


class SceneryToTb(unittest.TestCase):
    def setUp(self):
        d = tempfile.mkdtemp()
        p = os.path.join(d, "m.json")
        with open(p, "w") as f:
            json.dump(MAP, f)
        self.m = s.load_map(p)

    def test_rules_in_order(self):
        self.assertEqual(s.pick(self.m, "house 1", 50, 50), ("exact.p3d", "type"))
        self.assertEqual(s.pick(self.m, "stone_WALL_3", 8, 1), ("wall.p3d", "contains"))
        self.assertEqual(s.pick(self.m, "dacha", 9, 7), ("small.p3d", "size"))
        self.assertEqual(s.pick(self.m, "dacha", 7, 9), ("small.p3d", "size"), "orientation doesn't matter")
        self.assertEqual(s.pick(self.m, "dacha", 18, 12), ("big.p3d", "size"))
        self.assertEqual(s.pick(self.m, "factory", 80, 40), (None, "none"))
        self.assertEqual(s.pick(self.m, "thing", 0, 0), (None, "none"))

    def test_convert_lines(self):
        rows = [{"arma_x": "1000", "arma_y": "2000", "ground_h": "510.5", "type": "dacha", "heading_deg": "370", "len": "9", "wid": "7", "hgt": "6"},
                {"arma_x": "x", "arma_y": "1", "type": "bad"},
                {"arma_x": "1", "arma_y": "1", "type": "factory", "len": "80", "wid": "40"}]
        lines, unmapped, counts = s.convert(rows, self.m)
        self.assertEqual(lines, ['"small.p3d";201000.000;2000.000;10.00;0;0;1;510.500;'])
        self.assertEqual(len(unmapped), 2)
        self.assertEqual(counts["size"], 1)
        self.assertEqual(counts["none"], 2)

    def test_shipped_map_loads(self):
        m = s.load_map(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "config", "scenery_map.json"))
        self.assertTrue(m["by_size"])


if __name__ == "__main__":
    unittest.main()

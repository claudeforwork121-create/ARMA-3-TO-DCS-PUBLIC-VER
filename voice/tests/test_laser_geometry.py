"""Laser geometry check in the pilot's readback."""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import brain  # noqa: E402


def task(hdg, fdir, mark="laser"):
    return {"hdg": hdg, "friendlies": {"dir": fdir, "m": 800}, "mark": {"type": mark, "code": 1688}}


class TestLaserGeometry(unittest.TestCase):
    def test_toward_friendlies_flagged(self):
        self.assertIn(brain.laser_geometry_fix(task(180, "S")), (90, 270))

    def test_suggests_nearest_side(self):
        self.assertEqual(brain.laser_geometry_fix(task(200, "S")), 270)

    def test_perpendicular_ok(self):
        self.assertIsNone(brain.laser_geometry_fix(task(270, "S")))

    def test_away_from_friendlies_ok(self):
        self.assertIsNone(brain.laser_geometry_fix(task(0, "S")))

    def test_wraparound(self):
        self.assertIsNotNone(brain.laser_geometry_fix(task(350, "N")))

    def test_smoke_not_checked(self):
        self.assertIsNone(brain.laser_geometry_fix(task(180, "S", mark="smoke")))


if __name__ == "__main__":
    unittest.main()

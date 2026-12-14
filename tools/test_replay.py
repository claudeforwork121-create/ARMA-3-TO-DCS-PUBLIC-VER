"""Tests for replay.py.  python3 -m unittest test_replay -v"""
import json
import os
import socket
import tempfile
import threading
import unittest

import replay


class Replay(unittest.TestCase):
    def setUp(self):
        self.tf = replay.load_tf(None)

    def test_attack_sequence_and_accuracy(self):
        msgs = replay.attack(self.tf, 8000, 8000, "GBU_12", 270, 3000, error_m=0.0)
        kinds = [json.loads(m)["t"] for _, m in msgs]
        self.assertEqual(kinds[0], "hello")
        self.assertEqual(kinds.count("wshot"), 1)
        self.assertEqual(kinds.count("wimp"), 1)
        self.assertGreater(kinds.count("wpos"), 200)        # ~25 s fall at 10 Hz
        self.assertLess(kinds.index("wshot"), kinds.index("wimp"))
        seqs = [json.loads(m)["seq"] for _, m in msgs]
        self.assertEqual(seqs, sorted(seqs))
        imp = [json.loads(m) for _, m in msgs if json.loads(m)["t"] == "wimp"][0]
        x, y = self.tf.dcs_to_arma(imp["lat"], imp["lon"])
        self.assertLess(abs(x - 8000) + abs(y - 8000), 1.0)
        # the jet's last wpos before impact is near the target (bomb fell onto it)
        lastpos = [json.loads(m) for _, m in msgs if json.loads(m)["t"] == "wpos"][-1]
        wx, wy = self.tf.dcs_to_arma(lastpos["lat"], lastpos["lon"])
        self.assertLess(((wx - 8000) ** 2 + (wy - 8000) ** 2) ** 0.5, 60)
        # flying west (Arma heading 270): x decreases along the jet track
        jets = [json.loads(m) for _, m in msgs if json.loads(m)["t"] == "jet"]
        x0, _ = self.tf.dcs_to_arma(jets[0]["lat"], jets[0]["lon"])
        x1, _ = self.tf.dcs_to_arma(jets[-1]["lat"], jets[-1]["lon"])
        self.assertGreater(x0, x1)

    def test_record_play_loopback(self):
        msgs = replay.attack(self.tf, 5000, 5000, "MK_82", 90, 1500)[:120]
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.bind(("127.0.0.1", 0))
            port = probe.getsockname()[1]
        with tempfile.TemporaryDirectory() as d:
            out = os.path.join(d, "r.jsonl")
            box = {}
            th = threading.Thread(target=lambda: box.setdefault("n", replay.record(port, out, 1.5)))
            th.start()
            import time
            time.sleep(0.3)
            replay.play(msgs, "127.0.0.1", port, speed=0)
            th.join()
            self.assertEqual(box["n"], len(msgs))
            back = replay.read_jsonl(out)
            self.assertEqual([m for _, m in back], [m for _, m in msgs])


if __name__ == "__main__":
    unittest.main()

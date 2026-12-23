"""Arma radio app v1 (radio step R3): transmitter and mixer on a fake SRS server, no sound card.
    python3 -m unittest tests.test_radio_app      (from voice/; needs libopus)"""
import math, os, sys, time, unittest
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import opus  # noqa: E402
import srs  # noqa: E402


@unittest.skipUnless(opus.available(), "libopus not installed")
class RadioApp(unittest.TestCase):
    def setUp(self):
        import radio_app
        import test_srs
        self.ra = radio_app
        self.s = test_srs.FakeServer()
        self.clients = []

    def tearDown(self):
        for c in self.clients:
            c.close()

    def join(self, name, freq=40.4e6):
        c = srs.Client("127.0.0.1", self.s.port, name, [srs.radio("PRC-152", "r1", freq, srs.FM)])
        self.clients.append(c)
        self.assertTrue(c.ready.wait(3))
        return c

    def tone(self, f, n, start=0):
        return [int(6000 * math.sin(2 * math.pi * f * (start + i) / 16000)) for i in range(n)]

    def drain(self, c, mixer, wait=0.6):
        t = time.time()
        while time.time() - t < wait:
            try:
                k, x = c.events.get(timeout=0.05)
            except Exception:
                continue
            if k == "voice" and c.hears(x):
                mixer.feed(x)

    def test_one_second_of_talk_arrives_whole(self):
        a, b = self.join("ALPHA"), self.join("BRAVO")
        tx = self.ra.Transmitter(a)
        tx.mic(self.tone(400, 1000))
        self.assertEqual(tx.sent, 0, "nothing goes out without PTT")
        tx.keyed = True
        pos = 0
        for chunk in (300, 1000, 37, 5000, 2663, 7000):     # sound cards hand over odd sizes
            tx.mic(self.tone(400, chunk, pos)); pos += chunk
            time.sleep(0.02)
        tx.release()
        self.assertEqual(pos, 16000)
        self.assertEqual(tx.sent, 25, "1 s = 25 frames of 40 ms, the last one padded")
        mixer = self.ra.Mixer()
        self.drain(b, mixer)
        got = []
        while True:
            chunk = mixer.pull(320)
            if not any(chunk) and len(got) > 16000:
                break
            got.extend(chunk)
            if len(got) > 20000:
                break
        loud = sum(1 for v in got if abs(v) > 500)
        self.assertGreater(loud, 8000, "most of the second is heard")

    def test_two_speakers_are_mixed_and_other_nets_are_not(self):
        a, b, c = self.join("ALPHA"), self.join("BRAVO"), self.join("LISTEN")
        d = self.join("ELSEWHERE", freq=41.0e6)
        ta, tb, td = self.ra.Transmitter(a), self.ra.Transmitter(b), self.ra.Transmitter(d)
        for t in (ta, tb, td):
            t.keyed = True
        for k in range(10):
            ta.mic(self.tone(300, 640, k * 640))
            tb.mic(self.tone(700, 640, k * 640))
            td.mic(self.tone(900, 640, k * 640))
            time.sleep(0.04)
        mixer = self.ra.Mixer()
        self.drain(c, mixer)
        self.assertEqual(len(mixer.streams), 2, "ALPHA and BRAVO; ELSEWHERE is on another frequency")
        out = mixer.pull(640 * 4)
        self.assertTrue(any(out))
        self.assertTrue(all(-32768 <= v <= 32767 for v in out))

    def test_jitter_buffer_waits_for_two_frames(self):
        a, b = self.join("ALPHA"), self.join("BRAVO")
        tx = self.ra.Transmitter(a); tx.keyed = True
        tx.mic(self.tone(500, 640))
        mixer = self.ra.Mixer()
        self.drain(b, mixer, 0.3)
        self.assertFalse(any(mixer.pull(320)), "one frame isn't enough to start")
        tx.mic(self.tone(500, 640, 640))
        self.drain(b, mixer, 0.3)
        self.assertTrue(any(mixer.pull(320)))


if __name__ == "__main__":
    unittest.main()

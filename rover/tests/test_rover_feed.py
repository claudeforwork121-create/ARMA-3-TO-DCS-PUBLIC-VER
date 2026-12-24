"""ROVER feed on the pilot's PC, with the demo picture (no DCS, no screen grab).
    python3 -m unittest discover -s tests      (from rover/)"""
import io, os, socket, struct, sys, threading, time, unittest, urllib.request
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import rover_feed as rf  # noqa: E402


def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); p = s.getsockname()[1]; s.close(); return p


class Feed(unittest.TestCase):
    def test_frame_header(self):
        b = rf.pack_frame(7, 320, 320, b"\xff\xd8abc")
        magic, seq, w, h, n = rf.HEADER.unpack_from(b)
        self.assertEqual((magic, seq, w, h, n), (b"ROV1", 7, 320, 320, 5))
        self.assertEqual(b[rf.HEADER.size:], b"\xff\xd8abc")
        with self.assertRaises(ValueError):
            rf.pack_frame(1, 1, 1, b"x" * (rf.MAX_JPEG + 1))

    def test_presets(self):
        self.assertEqual(rf.preset_region("right-mfcd", 1440), (512, 928, 512, 512))
        self.assertEqual(rf.preset_region("plt-lmpd", 1080), (0, 568, 512, 512))

    def test_jpeg_is_small_and_labelled(self):
        from PIL import Image
        j = rf.encode(rf.demo_frame(1.0), (320, 320), 55, "HAWG 11")
        self.assertTrue(j.startswith(b"\xff\xd8"))
        self.assertLess(len(j), 30000, "small enough for Arma's network at a few frames a second")
        self.assertEqual(Image.open(io.BytesIO(j)).size, (320, 320))

    def test_end_to_end_bridge_and_browser(self):
        # a fake bridge DLL that reads frames
        srv = socket.socket(); srv.bind(("127.0.0.1", 0)); srv.listen()
        got = []

        def bridge():
            c, _ = srv.accept()
            buf = b""
            while len(got) < 3:
                d = c.recv(65536)
                if not d:
                    return
                buf += d
                while len(buf) >= rf.HEADER.size:
                    magic, seq, w, h, n = rf.HEADER.unpack_from(buf)
                    if len(buf) < rf.HEADER.size + n:
                        break
                    got.append((seq, buf[rf.HEADER.size:rf.HEADER.size + n]))
                    buf = buf[rf.HEADER.size + n:]

        threading.Thread(target=bridge, daemon=True).start()
        http = free_port()
        a = rf.parse(["--demo", "--bridge", f"127.0.0.1:{srv.getsockname()[1]}", "--http", str(http), "--fps", "10"])
        stop = threading.Event()
        threading.Thread(target=rf.run, args=(a,), kwargs={"stop": stop}, daemon=True).start()
        time.sleep(1.0)
        self.assertGreaterEqual(len(got), 3)
        self.assertEqual([s for s, _ in got[:3]], [1, 2, 3])
        self.assertTrue(got[0][1].startswith(b"\xff\xd8"))
        page = urllib.request.urlopen(f"http://127.0.0.1:{http}/").read()
        self.assertIn(b"/pod.mjpg", page)
        jpg = urllib.request.urlopen(f"http://127.0.0.1:{http}/pod.jpg").read()
        self.assertTrue(jpg.startswith(b"\xff\xd8"))
        r = urllib.request.urlopen(f"http://127.0.0.1:{http}/pod.mjpg")
        self.assertIn("multipart/x-mixed-replace", r.headers["Content-Type"])
        chunk = r.read(4000)
        self.assertIn(b"--rover", chunk)
        self.assertIn(b"\xff\xd8", chunk)
        r.close()
        stop.set()

    def test_no_bridge_is_fine(self):
        link = rf.BridgeLink(f"127.0.0.1:{free_port()}")
        self.assertFalse(link.send(b"x"))
        self.assertFalse(link.send(b"x"), "waits 3 s before trying again")


if __name__ == "__main__":
    unittest.main()

"""SRS client (radio step R2) against the protocol's own example and a fake SRS server.
    python3 -m unittest tests.test_srs      (from voice/; the Opus parts need libopus)"""
import math, os, queue, socket, sys, threading, time, unittest
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import srs  # noqa: E402
import opus  # noqa: E402

G = "ufYS_WlLVkmFPjqCgxz6GA"


class Protocol(unittest.TestCase):
    def test_protocol_example(self):
        want = bytes.fromhex("4F00 0600 0A00 000102030405 0000000000005940 04 00 01000000 0100000000000000 04".replace(" ", "")) + G.encode() * 2
        p = srs.VoicePacket(bytes(range(6)), [(100.0, 4, 0)], 1, 1, 4, G, G)
        self.assertEqual(p.encode(), want)
        kind, q = srs.classify(want)
        self.assertEqual(kind, "voice")
        self.assertEqual(q, p)

    def test_sizes_and_noise(self):
        self.assertEqual(srs.classify(G.encode()), ("ping", G))
        self.assertEqual(srs.classify(b"x" * 50)[0], "junk")
        smallest = srs.VoicePacket(b"", [(251e6, 0, 0)], 0, 1, 0, G, G).encode()
        self.assertEqual(len(smallest), 73)
        self.assertEqual(srs.classify(smallest)[0], "voice")
        self.assertEqual(srs.classify(smallest[:-1])[0], "junk")
        import random
        r = random.Random(7)
        for n in range(0, 300):
            srs.classify(bytes(r.randrange(256) for _ in range(n)))   # never raises

    def test_who_hears(self):
        r = srs.radio("PRC-152", "CAS", 40.4e6, srs.FM)
        self.assertTrue(srs.can_hear(r, 40.4e6 + 499, srs.FM))
        self.assertFalse(srs.can_hear(r, 40.4e6 + 500, srs.FM))
        self.assertFalse(srs.can_hear(r, 40.4e6, srs.AM))
        self.assertFalse(srs.can_hear(srs.unused_radio(), 1, srs.DISABLED))

    def test_shapes(self):
        ri = srs.radio_info([srs.radio("A", "B", 251e6, srs.AM)])
        self.assertEqual(len(ri["radios"]), 11)
        self.assertEqual(ri["radios"][0]["modulation"], srs.DISABLED)
        self.assertEqual(len(srs.new_guid()), 22)
        self.assertTrue(srs.line(srs.SYNC, {"x": 1}).endswith(b"\n"))
        pcm = srs.to_pcm16_16k([0.0, 1.0] * 22050, 44100)
        self.assertEqual(len(pcm), 16000)
        self.assertTrue(all(-32768 <= v <= 32767 for v in pcm))


class FakeServer:
    """Answers SYNC, echoes pings, forwards voice to clients whose radios hear it."""

    def __init__(self):
        self.tcp = socket.socket(); self.tcp.bind(("127.0.0.1", 0)); self.tcp.listen()
        self.port = self.tcp.getsockname()[1]
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); self.udp.bind(("127.0.0.1", self.port)); self.udp.settimeout(0.1)
        self.radios, self.ep, self.eam = {}, {}, []
        self.stop = False
        threading.Thread(target=self._accept, daemon=True).start()
        threading.Thread(target=self._voice, daemon=True).start()

    def _accept(self):
        while not self.stop:
            c, _ = self.tcp.accept()
            threading.Thread(target=self._conn, args=(c,), daemon=True).start()

    def _conn(self, c):
        import json
        buf = b""
        while True:
            d = c.recv(4096)
            if not d:
                return
            buf += d
            while b"\n" in buf:
                ln, buf = buf.split(b"\n", 1)
                m = json.loads(ln)
                if m["MsgType"] in (srs.SYNC, srs.RADIO_UPDATE):
                    self.radios[m["Client"]["ClientGuid"]] = m["Client"]["RadioInfo"]["radios"]
                    c.sendall(srs.line(srs.SYNC, None, Clients=[m["Client"]]))
                elif m["MsgType"] == srs.EAM_PASSWORD:
                    self.eam.append(m.get("ExternalAWACSModePassword"))

    def _voice(self):
        while not self.stop:
            try:
                d, frm = self.udp.recvfrom(65536)
            except socket.timeout:
                continue
            kind, x = srs.classify(d)
            if kind == "ping":
                self.ep[x] = frm
                self.udp.sendto(d, frm)
            elif kind == "voice":
                for g, ep in self.ep.items():
                    if g != x.sender_guid and any(srs.can_hear(r, f, m) for r in self.radios.get(g, [])[1:] for f, m, _ in x.freqs):
                        self.udp.sendto(d, ep)


class Network(unittest.TestCase):
    def test_two_clients_on_one_net(self):
        s = FakeServer()
        jtac = srs.Client("127.0.0.1", s.port, "VOODOO 21", [srs.radio("PRC-152", "CAS", 40.4e6, srs.FM)], eam_password="blue")
        pilot = srs.Client("127.0.0.1", s.port, "HAWG 11", [srs.radio("ARC-210", "CAS", 40.4e6, srs.FM)])
        self.assertTrue(jtac.ready.wait(3) and pilot.ready.wait(3))
        self.assertTrue(jtac.send_voice(b"\x01\x02\x03"))
        got = None
        t = time.time()
        while got is None and time.time() - t < 3:
            k, x = pilot.events.get(timeout=3)
            if k == "voice":
                got = x
        self.assertEqual(got.audio, b"\x01\x02\x03")
        self.assertEqual(got.sender_guid, jtac.guid)
        self.assertTrue(pilot.hears(got))
        self.assertEqual(s.eam, ["blue"])
        pilot.retune(1, 41e6, srs.FM)
        time.sleep(0.3)
        while not pilot.events.empty():
            pilot.events.get()
        jtac.send_voice(b"\x09")
        time.sleep(0.5)
        self.assertFalse(any(k == "voice" for k, _ in iter_queue(pilot.events)), "retuned away")
        jtac.close(); pilot.close()


def iter_queue(q):
    out = []
    while not q.empty():
        out.append(q.get())
    return out


@unittest.skipUnless(opus.available(), "libopus not installed")
class OnTheAir(unittest.TestCase):
    def test_opus_round_trip(self):
        enc, dec = opus.Encoder(), opus.Decoder()
        tone = [int(8000 * math.sin(2 * math.pi * 440 * i / 16000)) for i in range(640)]
        pkt = enc.encode(tone)
        self.assertTrue(0 < len(pkt) < 400)
        out = dec.decode(pkt)
        self.assertEqual(len(out), 640)
        with self.assertRaises(ValueError):
            enc.encode([0] * 100)

    def test_pilot_speaks_and_hears_a_whole_transmission(self):
        s = FakeServer()
        heard = queue.Queue()
        pilot = srs.SRSRadio("127.0.0.1", s.port, "HAWG 11", 251e6, srs.AM, on_transmission=heard.put, gap=0.3)
        jtac = srs.Client("127.0.0.1", s.port, "VOODOO 21", [srs.radio("PRC-117F", "CAS", 251e6, srs.AM)])
        self.assertTrue(jtac.ready.wait(3) and pilot.client.ready.wait(3))
        # the pilot says 0.5 s of tone: about 13 frames, paced in real time
        t0 = time.time()
        self.assertTrue(pilot.speak([0.3 * math.sin(2 * math.pi * 300 * i / 22050) for i in range(int(22050 * 0.5))], 22050))
        self.assertGreaterEqual(time.time() - t0, 0.45, "real-time pace, not a burst")
        time.sleep(0.2)
        frames = [x for k, x in iter_queue(jtac.events) if k == "voice"]
        self.assertGreaterEqual(len(frames), 12)
        self.assertEqual([f.packet_number for f in frames], sorted(f.packet_number for f in frames))
        # the JTAC keys up for 0.8 s: the pilot gets it as one transmission, after the gap
        enc = opus.Encoder()
        for k in range(20):
            jtac.send_voice(enc.encode([int(6000 * math.sin(2 * math.pi * 200 * (k * 640 + i) / 16000)) for i in range(640)]))
            time.sleep(0.04)
        audio = heard.get(timeout=3)
        self.assertAlmostEqual(len(audio) / 16000, 0.8, delta=0.1)
        self.assertTrue(heard.empty(), "one transmission, not one per packet")
        pilot.close(); jtac.close()


if __name__ == "__main__":
    unittest.main()

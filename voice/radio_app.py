"""Arma radio app, v1 (radio step R3, docs/design/radio-srs.md): one radio, push-to-talk, on SRS.

For an Arma player: talk to the DCS pilot, the AI pilot and the other players on one SRS frequency,
with no ACRE2, TFAR or TeamSpeak.

    python radio_app.py --srs 192.168.1.20 --name "VOODOO 21" --freq 40.4 --mod FM --ptt "caps lock"

  - hold the PTT key to transmit (16 kHz mic -> 40 ms Opus frames, real-time pace)
  - everything heard on the frequency plays on your speakers; two people at once are mixed
    (no radio sound effect yet: that comes with R5)
  - while you key up, what others send is still heard (SRS's own half-duplex rule is a server
    setting, IRL_RADIO_TX)
  - type a new frequency and Enter to retune (e.g. "41.5"), "fm" / "am" to switch modulation

Later steps follow the game instead of the keyboard: R4 (radio set from the in-game radio screen),
R5 (position, line of sight, intercom), R6 (direct speech, languages).
Needs: numpy, sounddevice, keyboard (as the AI pilot's live mode) and libopus (see opus.py).
"""
import argparse
import os
import queue
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import srs  # noqa: E402
import opus  # noqa: E402

RATE = 16000
FRAME = opus.FRAME          # 640 samples = 40 ms


class Mixer:
    """Decodes every speaker on the net separately and mixes them into one 16 kHz stream.

    feed(packet) from the network; pull(n) from the sound card callback. A short jitter buffer
    (start once 2 frames are queued) keeps the audio smooth when packets arrive unevenly."""

    def __init__(self, jitter_frames=2):
        self.jitter = jitter_frames * FRAME
        self.streams = {}          # tx guid -> [decoder, buffer list, started, last heard]
        self.lock = threading.Lock()

    def feed(self, p):
        with self.lock:
            st = self.streams.get(p.tx_guid)
            if st is None:
                st = self.streams[p.tx_guid] = [opus.Decoder(), [], False, time.time()]
            st[1].extend(st[0].decode(p.audio))
            st[3] = time.time()
            if len(st[1]) >= self.jitter:
                st[2] = True

    def pull(self, n):
        out = [0] * n
        with self.lock:
            now = time.time()
            for g in list(self.streams):
                st = self.streams[g]
                if st[2]:
                    take = st[1][:n]
                    del st[1][:n]
                    for i, v in enumerate(take):
                        out[i] += v
                    if not st[1]:
                        st[2] = False
                if not st[1] and now - st[3] > 2.0:
                    del self.streams[g]
        return [max(-32768, min(32767, v)) for v in out]

    def active(self):
        with self.lock:
            return sum(1 for st in self.streams.values() if st[1])


class Transmitter:
    """Collects mic samples while PTT is held and sends whole 40 ms frames."""

    def __init__(self, client):
        self.client = client
        self.enc = opus.Encoder()
        self.buf = []
        self.keyed = False
        self.sent = 0

    def mic(self, samples):
        if not self.keyed:
            self.buf = []
            return
        self.buf.extend(samples)
        while len(self.buf) >= FRAME:
            frame, self.buf = self.buf[:FRAME], self.buf[FRAME:]
            if self.client.send_voice(self.enc.encode(frame)):
                self.sent += 1

    def release(self):
        """PTT let go: send the last part frame, padded with silence, so the end isn't cut."""
        if self.buf:
            frame = self.buf + [0] * (FRAME - len(self.buf))
            self.client.send_voice(self.enc.encode(frame))
            self.sent += 1
        self.buf = []
        self.keyed = False


def run(a):
    import keyboard
    import numpy as np
    import sounddevice as sd

    mod = srs.MODULATIONS[a.mod.upper()]
    host, _, port = a.srs.partition(":")
    client = srs.Client(host, int(port or srs.DEFAULT_PORT), a.name.upper(),
                        [srs.radio("PRC-152", "radio 1", a.freq * 1e6, mod)], eam_password=a.password)
    mixer = Mixer()
    tx = Transmitter(client)

    def net():
        while True:
            k, x = client.events.get()
            if k == "voice" and client.hears(x):
                mixer.feed(x)
            elif k == "ready":
                print("  voice path ready")
            elif k == "gone":
                print("  SRS server closed the connection")

    def mic_cb(indata, frames, t, status):
        tx.mic((indata[:, 0] * 32767).astype(np.int16).tolist())

    def spk_cb(outdata, frames, t, status):
        outdata[:, 0] = np.asarray(mixer.pull(frames), dtype=np.float32) / 32768.0 * a.volume

    threading.Thread(target=net, daemon=True).start()
    with sd.InputStream(samplerate=RATE, channels=1, dtype="float32", blocksize=FRAME, callback=mic_cb), \
            sd.OutputStream(samplerate=RATE, channels=1, dtype="float32", blocksize=FRAME // 2, callback=spk_cb):
        print(f"{a.name.upper()} on {a.freq:.3f} {a.mod.upper()}. Hold [{a.ptt}] to talk. Type a frequency + Enter to retune, Ctrl+C to quit.")

        def keys():
            while True:
                keyboard.wait(a.ptt)
                tx.keyed = True
                while keyboard.is_pressed(a.ptt):
                    time.sleep(0.01)
                tx.release()

        threading.Thread(target=keys, daemon=True).start()
        for line in sys.stdin:
            w = line.strip().lower()
            if w in ("am", "fm"):
                mod = srs.MODULATIONS[w.upper()]
                client.retune(1, client.info["RadioInfo"]["radios"][1]["freq"], mod)
                print(f"  modulation {w.upper()}")
            else:
                try:
                    f = float(w)
                except ValueError:
                    print("  type a frequency in MHz (e.g. 40.4), or am / fm")
                    continue
                client.retune(1, f * 1e6, mod)
                print(f"  tuned to {f:.3f}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--srs", required=True, help="SRS server host[:port]")
    ap.add_argument("--name", required=True, help="your callsign as others see it, e.g. VOODOO 21")
    ap.add_argument("--freq", type=float, required=True, help="MHz")
    ap.add_argument("--mod", default="FM", choices=["AM", "FM", "am", "fm"])
    ap.add_argument("--ptt", default="caps lock")
    ap.add_argument("--password", help="SRS External AWACS Mode password for blue")
    ap.add_argument("--volume", type=float, default=1.0)
    run(ap.parse_args(argv))


if __name__ == "__main__":
    main()

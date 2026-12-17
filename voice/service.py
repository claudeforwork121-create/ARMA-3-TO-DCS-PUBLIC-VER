"""Voice service for the AI CAS pilot: push-to-talk -> Whisper -> pilot brain -> Arma, Piper replies.

Modes:
  python service.py --text              type JTAC calls; pilot replies print (no mic, no Arma needed)
  python service.py --text --fake-arma  also simulates Arma's events (IN call, spot, off) on a timer
  python service.py                     live: hold the PTT key and talk; needs the packages below
  python service.py --isr               buddy nights: your calls task the ISR drone instead of the jet

Live mode packages (Windows, Python 3.10+):
  pip install faster-whisper sounddevice numpy keyboard
  Piper: download piper.exe and one voice (.onnx + .json) from the Piper releases page,
  then pass --piper path\\to\\piper.exe --voice path\\to\\voice.onnx

Link to Arma (design section 9): the service sends JSON to UDP 127.0.0.1:49510 (the bridge
extension's AI CAS port) and listens on UDP 127.0.0.1:49511 for events {"t":"cas_event","ev":...}.
The extension side is extension/src/cas.rs; the Arma side is arma/ai_cas/.
"""
import argparse
import json
import os
import queue
import socket
import subprocess
import sys
import tempfile
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import brain  # noqa: E402
import isr  # noqa: E402
import coach  # noqa: E402

ARMA_ADDR = ("127.0.0.1", 49510)
EVENT_PORT = 49511
SAMPLE_RATE = 16000

# Primes Whisper with the words it should expect (improves numbers and brevity).
WHISPER_PROMPT = ("Hog 11, Anvil, nine-line follows. IP Alpha, heading 270, offset left, 6.2, "
                  "2100 feet, grid 38T LM 123 456, laser 1688, friendlies south 800, egress north. "
                  "Final attack heading 240 to 300. Readback correct. Cleared hot. Abort abort abort. "
                  "Continue dry. Niner. Tree. Fife. Talk-on. From your crosshairs, north 300. "
                  "What do you see. That's your target. Zoom in. Black hot. Affirm. Negative.")


class Output:
    def __init__(self, piper=None, voice=None, logfile=None):
        self.piper = piper
        self.voice = voice
        self.log = open(logfile, "a", encoding="utf-8") if logfile else None
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    def run(self, actions):
        for kind, payload in actions:
            if kind == "say":
                print(f"  PILOT: {payload}")
                self.speak(payload)
            elif kind == "send":
                print(f"  -> ARMA {json.dumps(payload)}")
                self.sock.sendto(json.dumps(payload).encode(), ARMA_ADDR)
            elif kind == "log":
                line = "[CAS] " + json.dumps(payload)
                print("  " + line)
                if self.log:
                    self.log.write(line + "\n"); self.log.flush()

    def speak(self, text):
        if not (self.piper and self.voice):
            return
        wav = os.path.join(tempfile.gettempdir(), "cas_pilot.wav")
        try:
            subprocess.run([self.piper, "--model", self.voice, "--output_file", wav],
                           input=text.encode(), check=True, capture_output=True)
            import sounddevice as sd  # noqa: WPS433
            import wave
            import numpy as np
            with wave.open(wav) as w:
                data = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
                rate = w.getframerate()
            sd.play(radio_filter(data, rate), rate)
            sd.wait()
        except Exception as e:  # keep the session alive if TTS fails
            print(f"  (TTS failed: {e})")


def radio_filter(samples, rate):
    """Rough radio sound: 300-3000 Hz band-pass and light clipping."""
    import numpy as np
    x = samples.astype(np.float32) / 32768.0
    spec = np.fft.rfft(x)
    freqs = np.fft.rfftfreq(len(x), 1.0 / rate)
    spec[(freqs < 300) | (freqs > 3000)] = 0
    y = np.fft.irfft(spec, n=len(x))
    y = np.clip(y * 2.0, -0.6, 0.6)
    return (y / 0.6 * 0.8 * 32767).astype(np.int16)


def event_listener(q):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", EVENT_PORT))
    while True:
        data, _ = s.recvfrom(65536)
        try:
            msg = json.loads(data.decode())
            if msg.get("t") in ("cas_event", "isr_event"):
                q.put(("event", msg.get("ev"), msg.get("data"), msg.get("t")))
        except ValueError:
            pass


class FakeArma:
    """Plays Arma's side in text mode: after a push, IN call at 6 s; after cleared hot, spot/off."""
    def __init__(self, q):
        self.q = q

    def on_send(self, msg):
        if msg.get("cmd") == "sensor":
            op = msg.get("op")
            if op in ("slew_dir", "slew_to", "describe"):
                self._later(1, "sensor", {"los": True, "desc": "crosshairs on a road junction, one building; a truck 40 meters east"})
            elif op in ("capture", "reject"):
                wrong = bool(msg.get("wrong"))
                self._later(1, "captured", {"desc": "a car" if wrong else "a truck", "grid": "123460" if wrong else "123456", "wrong": wrong})
            return
        if msg.get("t") == "cas_task":
            self._later(6, "in")
        elif msg.get("cmd") == "cleared_hot":
            self._later(4, "ten_seconds")
            self._later(8, "spot")
            self._later(14, "off")
            self._later(16, "impact", {"miss_m": 4})

    def _later(self, s, ev, data=None):
        threading.Timer(s, lambda: self.q.put(("event", ev, data, "cas_event"))).start()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--text", action="store_true", help="type calls instead of speaking")
    ap.add_argument("--fake-arma", action="store_true", help="simulate Arma events in text mode")
    ap.add_argument("--callsign", default="Hog 11")
    ap.add_argument("--jtac", default="Anvil")
    ap.add_argument("--mistakes", type=int, default=1, choices=[0, 1, 2, 3])
    ap.add_argument("--ptt", default="caps lock", help="push-to-talk key (live mode)")
    ap.add_argument("--model", default="small.en", help="Whisper model (live mode)")
    ap.add_argument("--piper", help="path to piper.exe")
    ap.add_argument("--voice", help="path to a Piper .onnx voice")
    ap.add_argument("--log", default="cas_log.txt")
    ap.add_argument("--isr", action="store_true", help="buddy nights: calls go to the ISR drone")
    ap.add_argument("--coach", type=int, default=1, choices=[0, 1, 2],
                    help="0 off, 1 hints after you fumble (default), 2 hints every time")
    ap.add_argument("--isr-callsign", default="Overlord")
    a = ap.parse_args()

    q = queue.Queue()
    out = Output(a.piper, a.voice, a.log)
    pilot = brain.Pilot(a.callsign, a.jtac, a.mistakes, coaching=a.coach)
    fake = FakeArma(q) if a.fake_arma else None
    if fake:
        orig = out.run

        def run_and_fake(actions):
            orig(actions)
            for k, p in actions:
                if k == "send":
                    fake.on_send(p)
        out.run = run_and_fake
    else:
        threading.Thread(target=event_listener, args=(q,), daemon=True).start()

    if a.isr:
        print(f"ISR mode: calls go to {a.isr_callsign}. Start with '{a.isr_callsign}, launch'.")
    else:
        out.run(pilot.start())

    if a.text:
        def reader():
            for line in sys.stdin:
                q.put(("say", line.strip(), None, None))
            q.put(("quit", None, None, None))
        threading.Thread(target=reader, daemon=True).start()
        print("Type JTAC calls (Ctrl+Z / Ctrl+D to quit).")
    else:
        threading.Thread(target=live_ptt, args=(a, q), daemon=True).start()
        print(f"Hold [{a.ptt}] to talk.")

    while True:
        try:
            kind, x, data, src = q.get(timeout=1.0)
        except queue.Empty:
            if not a.isr:
                out.run(pilot.tick())
            continue
        if kind == "quit":
            break
        if a.isr:
            if kind == "say" and x:
                print(f"JTAC: {x}")
                task, reply = isr.parse(coach.clean(x))
                acts = [("send", task)] if task else []
                out.run(acts + [("say", f"{a.isr_callsign}, {reply}")])
            elif kind == "event" and src == "isr_event":
                words = isr.event_words(x, data)
                if words:
                    out.run([("say", f"{a.isr_callsign}, {words}"), ("log", {"isr": x, **(data or {})})])
            continue
        if kind == "say" and x:
            print(f"JTAC: {x}")
            out.run(pilot.hear(x))
        elif kind == "event" and src == "cas_event":
            out.run(pilot.event(x, data))
        out.run(pilot.tick())


def live_ptt(a, q):
    import keyboard
    import numpy as np
    import sounddevice as sd
    from faster_whisper import WhisperModel

    model = WhisperModel(a.model, device="cpu", compute_type="int8")
    while True:
        keyboard.wait(a.ptt)
        frames = []
        with sd.InputStream(samplerate=SAMPLE_RATE, channels=1, dtype="float32",
                            callback=lambda d, n, t, s: frames.append(d.copy())):
            while keyboard.is_pressed(a.ptt):
                time.sleep(0.02)
        if not frames:
            continue
        audio = np.concatenate(frames)[:, 0]
        if len(audio) < SAMPLE_RATE * 0.3:
            continue
        t0 = time.time()
        segs, _ = model.transcribe(audio, language="en", initial_prompt=WHISPER_PROMPT,
                                   beam_size=5, vad_filter=True)
        text = " ".join(s.text for s in segs).strip()
        print(f"  (whisper {time.time() - t0:.1f}s)")
        if text:
            q.put(("say", text, None, None))


if __name__ == "__main__":
    main()

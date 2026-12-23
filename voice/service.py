"""Voice service for the AI CAS pilot: push-to-talk -> Whisper -> pilot brain -> Arma, Piper replies.

Modes:
  python service.py --text              type JTAC calls; pilot replies print (no mic, no Arma needed)
  python service.py --text --fake-arma  also simulates Arma's events (IN call, spot, off) on a timer
  python service.py                     live: hold the PTT key and talk; needs the packages below
  python service.py --isr               buddy nights: your calls task the ISR drone instead of the jet

Live mode packages (Windows, Python 3.10+):
  pip install faster-whisper sounddevice numpy scipy keyboard piper-tts
  Voice: --voice path\\to\\en_US-joe-medium.onnx (the pilot), --betty-voice path\\to\\en_US-amy-medium.onnx
  (the jet's voice warnings); --piper path\\to\\piper.exe is only needed if piper-tts isn't installed.
  The install\\ script sets all of this up and makes the launchers.

How he sounds (radio_fx.py): oxygen mask, cockpit noise, radio; his stress (stress.py) rises with
what happens in Arma and eases off over about a minute; lines.py words his calls. --swearing off
keeps it clean; --fx off gives the plain voice. Your own Betty clips: put warning.wav, altitude.wav,
pull_up.wav, fire_left.wav, fire_right.wav, bingo.wav in --betty-dir (default %LOCALAPPDATA%\\LongHaul\\betty).

Link to Arma (design section 9): the service sends JSON to UDP 127.0.0.1:49510 (the bridge
extension's AI CAS port) and listens on UDP 127.0.0.1:49511 for events {"t":"cas_event","ev":...}.
The extension side is extension/src/cas.rs; the Arma side is arma/ai_cas/.

On the radio net (SRS, docs/design/radio-srs.md step R2): --srs <host[:port]> --srs-freq <MHz>
[--srs-mod AM|FM] [--srs-password <EAM blue password>]. He then talks on that frequency instead of
your speakers, and hears you there: anything keyed on it goes to Whisper, so you talk to him with
your normal SRS push-to-talk. Needs libopus (see opus.py). --ptt none turns the keyboard PTT off.
"""
import argparse
import json
import os
import queue
import random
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
import lines  # noqa: E402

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
    def __init__(self, piper=None, voice=None, logfile=None, betty_voice=None, betty_dir=None, fx=True,
                 variety=True, ground=False):
        self.piper = piper
        self.voice = voice
        self.log = open(logfile, "a", encoding="utf-8") if logfile else None
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.pilot = None          # set by main(): stress level and cockpit context come from the brain
        self.variety = variety
        self.rng = random.Random()
        self.radio = None
        self.v = None
        self.srs = None            # srs.SRSRadio: when set, he talks on the radio net, not the speakers
        if voice and fx:
            try:
                import radio_fx  # noqa: WPS433 (needs numpy + scipy)
                self.v = radio_fx.Voice(voice, piper)
                bv = None
                if betty_voice and os.path.exists(betty_voice):
                    try:
                        bv = radio_fx.Voice(betty_voice, piper)
                    except Exception as e:
                        print(f"  (Betty voice not loaded: {e})")
                # the drone operator sits in a ground station: no mask, no cockpit, no Betty
                self.radio = radio_fx.Radio(self.v, mask=not ground, cockpit=not ground,
                                            betty=None if ground else bv, betty_dir=None if ground else betty_dir)
                self.radio.tract()   # warm up now, not on the first call
            except Exception as e:  # fall back to plain Piper with a simple radio filter
                print(f"  (voice effects off: {e})")
                self.radio = None

    def run(self, actions, reply=False):
        first_say = True
        for kind, payload in actions:
            if kind == "say":
                print(f"  PILOT: {payload}")
                if reply and first_say and self.variety:
                    time.sleep(self.reply_delay())
                first_say = False
                self.speak(payload)
            elif kind == "send":
                print(f"  -> ARMA {json.dumps(payload)}")
                self.sock.sendto(json.dumps(payload).encode(), ARMA_ADDR)
            elif kind == "log":
                line = "[CAS] " + json.dumps(payload)
                print("  " + line)
                if self.log:
                    self.log.write(line + "\n"); self.log.flush()

    def stress(self):
        return self.pilot.stress_level() if self.pilot else 0.0

    def reply_delay(self):
        """a person needs a moment to answer; less when he's wound up"""
        s = self.stress()
        return self.rng.uniform(0.5, 1.2) * (1 - 0.6 * s)

    def speak(self, text):
        if not self.voice:
            return
        try:
            if self.radio:
                s = self.stress()
                ctx = self.pilot.voice_ctx() if self.pilot else {}
                t = lines.speakable(text)
                if self.variety:
                    t = lines.humanize(t, s, self.rng)
                import radio_fx  # noqa: WPS433
                audio = self.radio.render(t, s, ctx)
                if self.srs:
                    self.srs.speak(audio, self.radio.sr)
                else:
                    radio_fx.play(audio, self.radio.sr)
                return
            if not self.piper:
                return
            wav = os.path.join(tempfile.gettempdir(), "cas_pilot.wav")
            subprocess.run([self.piper, "--model", self.voice, "--output_file", wav],
                           input=lines.speakable(text).encode(), check=True, capture_output=True)
            import sounddevice as sd  # noqa: WPS433
            import wave
            import numpy as np
            with wave.open(wav) as w:
                data = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
                rate = w.getframerate()
            if self.srs:
                self.srs.speak(radio_filter(data, rate) / 32768.0, rate)
            else:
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


def bind_events():
    """The port Arma's events come in on. Bound up front so a clash (a second copy of the pilot
    running) is a clear message at start, not a listener that quietly never hears Arma."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.bind(("127.0.0.1", EVENT_PORT))
    except OSError as e:
        print(f"  ERROR: can't listen for Arma on UDP {EVENT_PORT} ({e}). Is another AI Pilot window open? Close it and start again.")
        raise SystemExit(1)
    return s


def event_listener(q, s):
    bad = 0
    while True:
        try:
            data, _ = s.recvfrom(65536)
            msg = json.loads(data.decode())
            if isinstance(msg, dict) and msg.get("t") in ("cas_event", "isr_event"):
                q.put(("event", msg.get("ev"), msg.get("data"), msg.get("t")))
        except (ValueError, UnicodeDecodeError) as e:
            bad += 1
            if bad == 1 or bad % 100 == 0:
                print(f"  (message from Arma not understood, {bad} so far: {e})")
        except OSError as e:   # Windows reports some ICMP errors on recv; keep listening
            print(f"  (Arma link: {e})")
            time.sleep(0.2)


class FakeArma:
    """Plays Arma's side in text mode: after a push, IN call at 6 s; after cleared hot, spot/off."""
    def __init__(self, q):
        self.q = q

    def on_send(self, msg):
        if msg.get("cmd") == "check_in":
            now = time.localtime()
            m = (now.tm_hour * 60 + now.tm_min + 40) % 1440
            self._later(1, "station", {"now": time.strftime("%H%M", now), "until": f"{m // 60:02d}{m % 60:02d}"})
            return
        if msg.get("cmd") == "sensor":
            op = msg.get("op")
            if op in ("slew_dir", "slew_to", "describe"):
                self._later(1, "sensor", {"los": True, "desc": "crosshairs on a road junction, one building; a truck 40 meters east"})
            elif op in ("capture", "reject"):
                wrong = bool(msg.get("wrong"))
                self._later(1, "captured", {"desc": "a car" if wrong else "a truck", "grid": "123460" if wrong else "123456", "wrong": wrong})
            return
        sig = {"sig": round(random.uniform(0.45, 1.0), 2)}
        if msg.get("t") == "cas_task":
            self._later(6, "in", sig)
            if random.random() < 0.2:
                self._later(3, "taking_fire", {"where": random.choice(
                    ["the treeline north of the target", "the buildings east of the target", "the ridge south of your position"])})
        elif msg.get("cmd") == "cleared_hot":
            self._later(4, "ten_seconds", sig)
            self._later(8, "spot", sig)
            self._later(14, "off", sig)
            self._later(16, "impact", {"miss_m": 4})
            if random.random() < 0.4:   # practice the bad day too: a missile on the way off
                self._later(19, "defending", {"bear": random.choice(["N", "E", "S", "W", "NE", "SW"]), "agl": 1800})
                self._later(34, "defend_over", {"damaged": random.random() < 0.2})

    def _later(self, s, ev, data=None):
        threading.Timer(s, lambda: self.q.put(("event", ev, data, "cas_event"))).start()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--text", action="store_true", help="type calls instead of speaking")
    ap.add_argument("--fake-arma", action="store_true", help="simulate Arma events in text mode")
    ap.add_argument("--callsign", default="Hog 11")
    ap.add_argument("--jtac", default="Anvil")
    ap.add_argument("--mistakes", type=int, default=1, choices=[0, 1, 2, 3])
    ap.add_argument("--ptt", default="caps lock", help="push-to-talk key (live mode); none = off (e.g. on SRS)")
    ap.add_argument("--model", default="small.en", help="Whisper model (live mode)")
    ap.add_argument("--piper", help="path to piper.exe")
    ap.add_argument("--voice", help="the pilot's Piper .onnx voice (en_US-joe-medium)")
    ap.add_argument("--betty-voice", help="Piper voice for the jet's voice warnings (en_US-amy-medium)")
    ap.add_argument("--betty-dir", default=os.path.join(os.environ.get("LOCALAPPDATA", os.path.expanduser("~")), "LongHaul", "betty"),
                    help="folder with your own Betty clips (warning.wav, altitude.wav, ...)")
    ap.add_argument("--swearing", default="on", choices=["on", "off"], help="he swears when it gets bad (default on)")
    ap.add_argument("--fx", default="on", choices=["on", "off"], help="mask/cockpit/radio sound (default on)")
    ap.add_argument("--log", default="cas_log.txt")
    ap.add_argument("--isr", action="store_true", help="buddy nights: calls go to the ISR drone")
    ap.add_argument("--coach", type=int, default=1, choices=[0, 1, 2],
                    help="0 off, 1 hints after you fumble (default), 2 hints every time")
    ap.add_argument("--isr-callsign", default="Overlord")
    ap.add_argument("--srs", help="SRS server host[:port]: talk and listen on the radio net (radio step R2)")
    ap.add_argument("--srs-freq", type=float, help="the CAS net in MHz, e.g. 251.0 or 40.4")
    ap.add_argument("--srs-mod", default="AM", choices=["AM", "FM"])
    ap.add_argument("--srs-password", help="SRS External AWACS Mode password for blue (if the server needs one)")
    ap.add_argument("--srs-listen", default="on", choices=["on", "off"], help="send what he hears on the net to Whisper (default on)")
    a = ap.parse_args()
    if a.srs and not a.srs_freq:
        ap.error("--srs needs --srs-freq")

    q = queue.Queue()
    out = Output(a.piper, a.voice, a.log, betty_voice=a.betty_voice, betty_dir=a.betty_dir,
                 fx=a.fx == "on", ground=a.isr)
    pilot = brain.Pilot(a.callsign, a.jtac, a.mistakes, coaching=a.coach, variety=True,
                        swearing=a.swearing == "on")
    out.pilot = None if a.isr else pilot
    if a.srs:
        start_srs(a, out, q)
    fake = FakeArma(q) if a.fake_arma else None
    if fake:
        orig = out.run

        def run_and_fake(actions, reply=False):
            orig(actions, reply=reply)
            for k, p in actions:
                if k == "send":
                    fake.on_send(p)
        out.run = run_and_fake
    else:
        threading.Thread(target=event_listener, args=(q, bind_events()), daemon=True).start()

    if a.isr:
        print(f"ISR mode: calls go to {a.isr_callsign}. Start with '{a.isr_callsign}, launch'.")
    else:
        # he checks in when Arma answers with its clock (when he has to leave); without Arma, after a few seconds
        out.run([("send", {"t": "cas_cmd", "cmd": "check_in"})])
    checkin_by = time.time() + 8

    if a.text:
        def reader():
            for line in sys.stdin:
                q.put(("say", line.strip(), None, None))
            q.put(("quit", None, None, None))
        threading.Thread(target=reader, daemon=True).start()
        print("Type JTAC calls (Ctrl+Z / Ctrl+D to quit).")
    elif a.ptt != "none":
        threading.Thread(target=live_ptt_safe, args=(a, q), daemon=True).start()
        print(f"Hold [{a.ptt}] to talk.")

    while True:
        try:
            kind, x, data, src = q.get(timeout=1.0)
        except queue.Empty:
            if not a.isr:
                if not pilot.checked_in and time.time() > checkin_by:
                    print("  (no answer from Arma yet: checking in without a time)")
                    out.run(pilot.start())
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
        try:
            if kind == "say" and x:
                print(f"JTAC: {x}")
                out.run(pilot.hear(x), reply=True)
            elif kind == "event" and src == "cas_event":
                out.run(pilot.event(x, data))
            out.run(pilot.tick())
        except Exception:   # one bad call or event must not end the session; the log says what broke
            import traceback
            err = traceback.format_exc()
            print("  (pilot error, session continues)\n" + err)
            out.run([("log", {"error": err.strip().splitlines()[-1], "kind": kind, "x": x})])


def live_ptt_safe(a, q):
    """Push-to-talk, but a missing microphone or package says so instead of silently doing nothing."""
    while True:
        try:
            live_ptt(a, q)
        except ImportError as e:
            print(f"  ERROR: push-to-talk needs a package that isn't installed ({e}). Run install\\Install Long Haul.bat, or use --text.")
            return
        except Exception as e:
            print(f"  ERROR in push-to-talk ({type(e).__name__}: {e}). Check the microphone; trying again in 5 s.")
            time.sleep(5)


_whisper = {}
_whisper_lock = threading.Lock()


def whisper(a):
    """one Whisper model for both the keyboard PTT and the radio net"""
    with _whisper_lock:
        if "m" not in _whisper:
            from faster_whisper import WhisperModel
            _whisper["m"] = WhisperModel(a.model, device="cpu", compute_type="int8")
        return _whisper["m"]


def transcribe(a, audio):
    import numpy as np
    t0 = time.time()
    segs, _ = whisper(a).transcribe(np.asarray(audio, dtype="float32"), language="en", initial_prompt=WHISPER_PROMPT,
                                    beam_size=5, vad_filter=True)
    text = " ".join(s.text for s in segs).strip()
    print(f"  (whisper {time.time() - t0:.1f}s)")
    return text


def start_srs(a, out, q):
    """Put him on the SRS net: his voice goes out on --srs-freq, and every transmission heard there goes
    to Whisper (on its own thread, so a long transcription never holds up the radio)."""
    import srs   # noqa: WPS433
    host, _, port = a.srs.partition(":")
    heard = queue.Queue()

    def to_whisper():
        while True:
            audio = heard.get()
            try:
                text = transcribe(a, audio)
            except Exception as e:
                print(f"  (SRS: Whisper failed: {e})")
                continue
            if text:
                q.put(("say", text, None, None))

    name = a.isr_callsign if a.isr else a.callsign
    try:
        out.srs = srs.SRSRadio(host, int(port or srs.DEFAULT_PORT), name.upper(), a.srs_freq * 1e6, srs.MODULATIONS[a.srs_mod],
                               eam_password=a.srs_password, on_transmission=heard.put if a.srs_listen == "on" else None)
    except Exception as e:
        print(f"  ERROR: couldn't join SRS at {a.srs} ({type(e).__name__}: {e}). He'll use the speakers instead.")
        return
    if a.srs_listen == "on":
        threading.Thread(target=to_whisper, daemon=True).start()
    print(f"On SRS {a.srs} as {name.upper()}, {a.srs_freq:.3f} {a.srs_mod}: key up on that frequency to talk to him.")


def live_ptt(a, q):
    import keyboard
    import numpy as np
    import sounddevice as sd

    whisper(a)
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
        text = transcribe(a, audio)
        if text:
            q.put(("say", text, None, None))


if __name__ == "__main__":
    main()

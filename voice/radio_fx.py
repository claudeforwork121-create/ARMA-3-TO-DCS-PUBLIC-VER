"""How the AI pilot sounds: Joe (Piper) speaking through an oxygen mask, from a jet cockpit, over a radio.

render(text, stress, ctx) turns one radio call into audio:
  - delivery: whole sentences (Piper keeps its natural phrasing); stress (0 calm .. 1 panic) makes him
    faster with shorter pauses, slightly higher (at most +6%, done by resampling, no pitch-shift artifacts),
    louder and brighter, a little unsteady, and gasping between sentences.
  - breaths built from Joe's own vocal tract (LPC), the way a real breath gets its sound; soft and slow
    when calm, sharp gasps and hard exhales under stress.
  - oxygen mask: boxy mask-mic tone, demand-regulator hiss on inhales, exhale valve click.
  - cockpit: engine/wind bed behind the voice (louder when he's working hard), missile-warning tone and
    flare thumps while defending, G-strain grunts when he's breaking.
  - radio: key-up click, squelch tail, hiss; under stress he sometimes keys late (first syllable clipped)
    and overdrives the mic; a weak signal (ctx["sig"], distance/terrain from Arma) adds noise and dropouts.

Needs numpy and scipy. Piper runs in-process (pip package piper-tts) or through piper.exe.
"""
import io
import os
import random
import re
import subprocess
import tempfile
import wave

import numpy as np
from scipy.linalg import solve_toeplitz
from scipy.signal import butter, lfilter, resample_poly, sosfilt


# ------------------------------------------------------------------ Piper
class Voice:
    """Piper voice; in-process when the piper-tts package is installed, else piper.exe."""

    def __init__(self, model, piper_exe=None):
        self.model = model
        self.exe = piper_exe
        self.sr = 22050
        self._v = None
        cfg = model + ".json"
        if os.path.exists(cfg):
            import json
            try:
                self.sr = int(json.load(open(cfg, encoding="utf-8"))["audio"]["sample_rate"])
            except (KeyError, ValueError, OSError):
                pass
        try:
            from piper import PiperVoice  # noqa: WPS433
            self._v = PiperVoice.load(model)
            self.sr = self._v.config.sample_rate
        except Exception:  # package missing or old: fall back to the exe
            self._v = None
        if self._v is None and not (piper_exe and os.path.exists(piper_exe)):
            raise RuntimeError("no Piper: install piper-tts (pip) or pass piper.exe")

    def synth(self, text, length_scale=1.0, noise_scale=0.667, noise_w=0.8):
        if self._v is not None:
            from piper import SynthesisConfig  # noqa: WPS433
            buf = io.BytesIO()
            with wave.open(buf, "wb") as w:
                self._v.synthesize_wav(text, w, syn_config=SynthesisConfig(
                    length_scale=length_scale, noise_scale=noise_scale, noise_w_scale=noise_w))
            buf.seek(0)
            data = buf
        else:
            out = os.path.join(tempfile.gettempdir(), "lh_piper_%d.wav" % os.getpid())
            subprocess.run([self.exe, "--model", self.model, "--output_file", out,
                            "--length_scale", str(length_scale), "--noise_scale", str(noise_scale),
                            "--noise_w", str(noise_w)], input=text.encode(), check=True, capture_output=True)
            data = out
        with wave.open(data) as w:
            a = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768
        idx = np.where(np.abs(a) > 0.01)[0]
        if len(idx):  # trim Piper's own silence so we control the gaps
            a = a[max(0, idx[0] - int(0.01 * self.sr)): idx[-1] + int(0.04 * self.sr)]
        return a * 0.55


# ------------------------------------------------------------------ small DSP helpers
def fade(a, sr, ms=12):
    n = min(int(ms / 1000 * sr), len(a) // 2)
    if n > 1:
        w = 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, n))
        a = a.copy()
        a[:n] *= w
        a[-n:] *= w[::-1]
    return a


def band(n, lo, hi, sr, g):
    sos = butter(2, [lo, min(hi, sr / 2 * 0.95)], "bandpass", fs=sr, output="sos")
    x = sosfilt(sos, g.standard_normal(n)).astype(np.float32)
    return x / (np.abs(x).max() + 1e-9)


def biquad(a, sr, kind, f, gain_db=0.0, q=0.707):
    """RBJ peaking / high-shelf filter."""
    A = 10 ** (gain_db / 40)
    w = 2 * np.pi * f / sr
    al = np.sin(w) / (2 * q)
    c = np.cos(w)
    if kind == "peak":
        b = [1 + al * A, -2 * c, 1 - al * A]
        d = [1 + al / A, -2 * c, 1 - al / A]
    else:  # high shelf
        s = 2 * np.sqrt(A) * al
        b = [A * ((A + 1) + (A - 1) * c + s), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - s)]
        d = [(A + 1) - (A - 1) * c + s, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - s]
    return lfilter(np.array(b) / d[0], np.array(d) / d[0], a).astype(np.float32)


def pass_band(a, sr, lo, hi):
    sos = butter(4, [lo, hi], "bandpass", fs=sr, output="sos")
    return sosfilt(sos, a).astype(np.float32)


def compress(a, sr, thresh=0.1, ratio=6.0, rel=0.08):
    """fast-attack, smooth-release compressor (vectorised)"""
    k = np.exp(-1 / (rel * sr))
    env = lfilter([1 - k], [1, -k], np.abs(a))
    env = np.maximum(env, np.abs(a) * 0.5)
    over = np.maximum(env / thresh, 1.0)
    return (a / over ** (1 - 1 / ratio)).astype(np.float32)


def tremor(a, sr, g, depth):
    """irregular pitch wobble (3-7 Hz); depth = max pitch deviation as a fraction"""
    if depth <= 0 or len(a) < 2000:
        return a
    w = band(len(a) + 2000, 3, 7, sr, g)[1000:-1000]
    pos = np.cumsum(1 + depth * w)
    pos = (pos - pos[0]) * (len(a) - 1) / (pos[-1] - pos[0])
    return np.interp(pos, np.arange(len(a)), a).astype(np.float32)


def pitch_up(a, ratio):
    """raise pitch by resampling (also shortens; the caller slows Piper by the same ratio)"""
    if abs(ratio - 1) < 0.004:
        return a
    up = 200
    return resample_poly(a, up, int(round(up * ratio))).astype(np.float32)


def sentences(tx):
    return [p.strip() for p in re.findall(r"[^.!?]+[.!?]?", tx) if p.strip()]


# ------------------------------------------------------------------ the renderer
BETTY = {  # the jet's voice warning system ("Bitchin' Betty"); she repeats herself
    "warning": "Warning. Warning.",
    "altitude": "Altitude. Altitude.",
    "pull_up": "Pull up. Pull up.",
    "fire_left": "Engine fire, left. Engine fire, left.",
    "fire_right": "Engine fire, right. Engine fire, right.",
    "bingo": "Bingo. Bingo.",
}


class Radio:
    def __init__(self, voice, seed=None, mask=True, cockpit=True, radio=True, betty=None, betty_dir=None):
        """betty: a Voice (female Piper voice) for the jet's voice warnings, or None.
        betty_dir: a folder of your own clips (warning.wav, altitude.wav, pull_up.wav, fire_left.wav,
        fire_right.wav, bingo.wav); a clip there is used instead of the generated voice."""
        self.betty_voice = betty
        self.betty_dir = betty_dir
        self._betty = {}
        self.v = voice
        self.sr = voice.sr
        self.rng = random.Random(seed)
        self.g = np.random.default_rng(seed)
        self.mask, self.cockpit, self.radio = mask, cockpit, radio
        self._tract = None

    # ---- breaths from Joe's vocal tract
    def tract(self):
        if self._tract is None:
            t = {}
            for k, word in (("ah", "Ah."), ("uh", "Uh."), ("ih", "Hih.")):
                a = self.v.synth(word, 1.6, 0.3, 0.3)
                e = np.convolve(a ** 2, np.ones(400) / 400, "same")
                c = int(np.argmax(e))
                seg = a[max(0, c - 700): c + 700]
                x = np.append(seg[0], seg[1:] - 0.94 * seg[:-1]) * np.hanning(len(seg))
                r = np.correlate(x, x, "full")[len(x) - 1: len(x) + 21]
                r[0] *= 1.0001
                t[k] = np.concatenate([[1], -solve_toeplitz(r[:-1], r[1:])])
            self._tract = t
        return self._tract

    def breath(self, kind, dur, peak, stress):
        """kind: 'in' (calm inhale), 'gasp' (sharp inhale), 'out' (exhale)"""
        sr, g, rng = self.sr, self.g, self.rng
        n = int(dur * sr)
        t = np.linspace(0, 1, n)
        tr = self.tract()
        shape = tr["ih"] if kind != "out" else tr["ah" if rng.random() < 0.5 else "uh"]
        vs = lfilter([1], shape, g.standard_normal(n)).astype(np.float32)
        vs /= np.abs(vs).max() + 1e-9
        hiss, low = band(n, 2500, 7500, sr, g), band(n, 150, 700, sr, g)
        if kind == "out":
            mix = 0.8 * vs + 0.15 * hiss + 0.25 * low
            env = (1 - np.exp(-t / 0.04)) * np.exp(-t / (0.35 + 0.2 * rng.random()))
        else:
            sharp = 0.15 + 0.35 * (1 - stress) if kind == "in" else 0.06
            mix = 0.55 * vs + (0.25 + 0.45 * t * (0.5 + stress)) * hiss + 0.2 * low
            env = np.clip(t / sharp, 0, 1) ** 1.6 * np.clip((1 - t) / (0.06 if kind == "gasp" else 0.18), 0, 1) ** 0.8
        env = env * (1 + 0.3 * band(n, 6, 30, sr, g))
        b = mix * env
        b = b / (np.abs(b).max() + 1e-9) * peak * 0.55
        if self.mask and kind != "out":
            # demand regulator opens on the inhale: a flat airy hiss riding on it
            reg = band(n, 3000, 9000, sr, g) * np.clip(t / 0.05, 0, 1) * np.clip((1 - t) / 0.08, 0, 1)
            b = b + reg * peak * 0.55 * (0.35 + 0.3 * stress)
        if self.mask and kind == "out":
            b = np.concatenate([b, self.click(0.25 * peak)])  # exhale valve snaps shut
        if kind == "in" and stress < 0.4 and rng.random() < 0.45:  # soft mouth click before a calm breath
            b = np.concatenate([self.click(0.3 * peak, lo=1500, hi=4000), np.zeros(int(0.03 * sr), np.float32), b])
        return fade(b.astype(np.float32), sr, 20)

    def click(self, peak, lo=800, hi=5000):
        n = int(0.012 * self.sr)
        k = band(n, lo, hi, self.sr, self.g) * np.exp(-np.arange(n) / (0.0015 * self.sr))
        return (k * peak).astype(np.float32)

    def grunt(self, stress):
        """G-strain 'hk': tight voiced push through the throat, cut off by a closed glottis"""
        sr, g, rng = self.sr, self.g, self.rng
        dur = rng.uniform(0.14, 0.24)
        n = int(dur * sr)
        f0 = rng.uniform(95, 125) * (1 + 0.05 * stress)
        ph = np.cumsum(f0 * (1 + 0.04 * band(n, 10, 40, sr, g)) / sr)
        pulses = (np.diff(np.floor(ph), prepend=0) > 0).astype(np.float32)
        src = lfilter([1], [1, -0.97], pulses) + 0.25 * g.standard_normal(n)
        v = lfilter([1], self.tract()["uh"], src).astype(np.float32)
        t = np.linspace(0, 1, n)
        v *= np.clip(t / 0.15, 0, 1) * (t < 0.93)
        v = np.tanh(v / (np.abs(v).max() + 1e-9) * 2.5)
        v = v / (np.abs(v).max() + 1e-9) * 0.42 * (0.7 + 0.3 * stress)
        k = self.click(0.12, 1500, 5000)  # the 'k' as the throat closes
        return np.concatenate([fade(v, sr, 6), k]).astype(np.float32)

    # ---- one radio call
    def render(self, text, stress=0.0, ctx=None):
        ctx = ctx or {}
        s = float(min(1.0, max(0.0, stress)))
        sr, g, rng = self.sr, self.g, self.rng
        defending = bool(ctx.get("defending"))
        sn = sentences(text)
        seg = []
        if s > 0.45:
            seg += [self.breath("gasp", rng.uniform(0.18, 0.26), 0.05 + 0.09 * s, s), self.sil(rng.uniform(0.01, 0.03))]
        elif len(text.split()) >= 6:
            seg += [self.breath("in", rng.uniform(0.32, 0.45), 0.025, s), self.sil(rng.uniform(0.06, 0.12))]
        lead = sum(len(x) for x in seg)
        pitch = 1 + 0.06 * max(0.0, s - 0.2) / 0.8
        for i, p in enumerate(sn):
            pi = pitch * rng.uniform(0.995, 1.005) if pitch > 1.005 else 1.0
            ls = (1 - 0.27 * s) * rng.uniform(0.97, 1.03) * pi  # slower here, the resample speeds it back up
            a = pitch_up(self.v.synth(p, ls, 0.7 + 0.05 * s, 0.8 + 0.1 * s), pi)
            if s > 0.5:
                a = biquad(a, sr, "shelf", 3000, 1.5 * s) * (1 + 0.3 * s)
            if s > 0.6:
                a = tremor(a, sr, g, 0.006 * s * (1.6 if defending else 1.0))
            if defending and s > 0.6:  # straining against the G: uneven, squeezed words
                n = len(a)
                a = a * (1 - 0.25 * np.clip(band(n, 2, 6, sr, g), 0, 1))
            seg.append(fade(a, sr))
            if i < len(sn) - 1:
                gap = rng.uniform(0.25, 0.38) * (1 - 0.7 * s)
                if defending and s > 0.6 and rng.random() < 0.6:
                    seg += [self.sil(gap * 0.2), self.grunt(s), self.sil(0.03),
                            self.breath("gasp", rng.uniform(0.12, 0.18), 0.05 + 0.08 * s, s), self.sil(0.02)]
                elif s > 0.5 and rng.random() < 0.4 + 0.6 * s:
                    seg += [self.sil(gap * 0.3), self.breath("gasp", rng.uniform(0.15, 0.22), 0.04 + 0.08 * s, s), self.sil(0.02)]
                else:
                    seg.append(self.sil(gap))
        if s > 0.55:
            seg += [self.sil(rng.uniform(0.05, 0.1)), self.breath("out", rng.uniform(0.25, 0.4), 0.03 + 0.05 * s, s)]
        x = np.concatenate(seg)

        # keyed late: the start of the first word never made it on air
        if self.radio and s > 0.4 and rng.random() < 0.5 * (s - 0.4) / 0.6:
            x = x[lead + int(rng.uniform(0.05, 0.12) * sr):]

        if self.mask:
            x = biquad(x, sr, "peak", 950, 5.0, 1.1)
            x = biquad(x, sr, "peak", 2600, 2.5, 1.5)
            x = pass_band(x, sr, 140, min(7000, sr / 2 * 0.9))

        warn = [k for k in ctx.get("betty", []) if k in BETTY and (self.betty_voice or self._clip(k) is not None)]
        if warn:  # Betty in his headset, picked up by the hot mic behind his voice
            b = np.concatenate([np.concatenate([self.betty(k), self.sil(0.25)]) for k in warn])
            at = int(self.rng.uniform(0.05, 0.3) * sr)
            if at + len(b) > len(x):
                x = np.concatenate([x, self.sil((at + len(b) - len(x)) / sr + 0.1)])
            x[at: at + len(b)] += b * 0.38

        if self.cockpit:
            x = x + self.cockpit_bed(len(x), s, defending, "flare" in text.lower())

        if self.radio:
            if s > 0.6:  # shouting into the mic overdrives the transmitter
                drive = 1 + 3 * (s - 0.6)
                x = np.tanh(x * drive * 1.6) / np.tanh(1.6 * drive) * 0.9
            sig = float(ctx.get("sig", 1.0))
            x = pass_band(x, sr, 350, 3000 - 700 * (1 - sig))
            x = compress(x, sr)
            x = x / (np.abs(x).max() + 1e-9) * 0.7
            x = self.wrap(x, sig)
        else:
            x = x / (np.abs(x).max() + 1e-9) * 0.8
        return x.astype(np.float32)

    def _clip(self, key):
        """your own Betty clip for key (a .wav in betty_dir), resampled to this voice's rate, or None"""
        if not self.betty_dir:
            return None
        f = os.path.join(self.betty_dir, key + ".wav")
        if not os.path.exists(f):
            return None
        try:
            with wave.open(f) as w:
                ch, sw, rate = w.getnchannels(), w.getsampwidth(), w.getframerate()
                raw = w.readframes(w.getnframes())
        except (wave.Error, OSError):
            return None
        if sw != 2:
            return None
        a = np.frombuffer(raw, np.int16).astype(np.float32) / 32768
        if ch > 1:
            a = a.reshape(-1, ch).mean(axis=1)
        if rate != self.sr:
            a = resample_poly(a, self.sr, rate).astype(np.float32)
        return fade(a / (np.abs(a).max() + 1e-9), self.sr, 5).astype(np.float32)

    def betty(self, key):
        """flat, clipped, slightly digital warning voice, resampled to this voice's rate"""
        if key not in self._betty:
            own = self._clip(key)
            if own is not None:
                self._betty[key] = own
                return own
            bv = self.betty_voice
            a = bv.synth(BETTY[key], 0.86, 0.25, 0.3)
            if bv.sr != self.sr:
                a = resample_poly(a, self.sr, bv.sr).astype(np.float32)
            # old voice-warning hardware: 8 kHz, a few bits, narrow band, hard limited
            lo = resample_poly(a, 8000, self.sr)
            lo = np.round(lo * 64) / 64
            a = resample_poly(lo, self.sr, 8000).astype(np.float32)[: len(a)]
            a = pass_band(a, self.sr, 350, 3400)
            a = np.tanh(a / (np.abs(a).max() + 1e-9) * 2.0)
            self._betty[key] = fade(a / (np.abs(a).max() + 1e-9), self.sr, 5).astype(np.float32)
        return self._betty[key]

    def sil(self, sec):
        return np.zeros(int(max(0.0, sec) * self.sr), np.float32)

    def cockpit_bed(self, n, s, defending, flares):
        sr, g, rng = self.sr, self.g, self.rng
        t = np.arange(n) / sr
        rumble = band(n, 40, 600, sr, g)
        wind = band(n, 600, 4000, sr, g)
        wob = 1 + 0.15 * band(n, 0.2, 2, sr, g)
        f1 = rng.uniform(400, 440)
        whine = 0.25 * np.sin(2 * np.pi * f1 * t + 3 * band(n, 0.5, 3, sr, g)) \
            + 0.12 * np.sin(2 * np.pi * rng.uniform(3000, 3300) * t)
        lvl = 0.012 + 0.012 * s
        bed = lvl * wob * (0.7 * rumble + 0.35 * wind + 0.3 * whine)
        if defending:  # missile launch warning: fast high warble
            sq = (np.sin(2 * np.pi * 9 * t) > 0)
            f = np.where(sq, 1150, 1500)
            bed += 0.03 * np.sin(2 * np.pi * np.cumsum(f) / sr)
        if flares:
            for k in range(rng.randint(3, 6)):
                at = int((0.25 + k * rng.uniform(0.3, 0.42)) * sr)
                m = int(0.12 * sr)
                if at + m < n:
                    th = band(m, 40, 300, sr, g) * np.exp(-np.arange(m) / (0.03 * sr))
                    bed[at: at + m] += 0.09 * th
        return bed.astype(np.float32)

    def wrap(self, x, sig):
        """key-up click, hiss, squelch tail, and a weak signal's noise and dropouts"""
        sr, g, rng = self.sr, self.g, self.rng
        pre, post = int(0.12 * sr), int(0.16 * sr)
        n = len(x) + pre + post
        noise = 0.006 + 0.05 * (1 - sig) ** 2
        hiss = band(n, 400, 3000, sr, g)
        hiss *= noise / (hiss.std() + 1e-9)
        a = np.concatenate([np.zeros(pre, np.float32), x, np.zeros(post, np.float32)])
        if sig < 0.6:  # dropouts: the signal fades in and out
            for _ in range(int(1 + 8 * (0.6 - sig) * len(x) / sr)):
                at = rng.randrange(pre, pre + max(1, len(x)))
                m = int(rng.uniform(0.03, 0.12 + 0.2 * (0.6 - sig)) * sr)
                w = np.ones(m, np.float32) - np.hanning(m) * rng.uniform(0.6, 1.0)
                a[at: at + m] *= w[: len(a[at: at + m])]
        a += hiss
        a[:8] += np.array([0.5, -0.4, 0.3, -0.2, 0.12, -0.08, 0.04, -0.02], np.float32)
        m = int(0.09 * sr)
        a[-post: -post + m] += band(m, 400, 3000, sr, g) * 0.03 * np.linspace(1, 0, m)
        return a


def play(samples, sr):
    import sounddevice as sd  # noqa: WPS433
    sd.play(np.clip(samples, -1, 1), sr)
    sd.wait()

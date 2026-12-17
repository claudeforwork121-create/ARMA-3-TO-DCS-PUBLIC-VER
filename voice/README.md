# Voice service: AI CAS pilot

Push-to-talk → Whisper (CPU) → 9-line parser → pilot brain → Arma, with Piper speaking the pilot's replies. Design: `../AI CAS Pilot Design.md`.

| File | What |
|---|---|
| `nineline.py` | Parser: spoken digits, NATO letters, grids, the 9-line, corrections, restrictions, brevity words |
| `brain.py` | Pilot state machine and mistake model (levels 0–3) |
| `service.py` | Push-to-talk, Whisper, Piper, UDP to Arma (127.0.0.1:49510 out, 49511 events in) |
| `coach.py` | Forgiving input: fillers, stutters, mid-call corrections, misheard brevity (fuzzy cleared hot is confirmed first), coaching hints |
| `talkon.py` | Sensor talk-on calls: slew from the crosshairs, describe, capture, reject, zoom, WHOT/BHOT/TV |
| `isr.py` | ISR drone operator: launch / orbit / slew / track / sparkle / snake / BDA / RTB (`--isr`) |
| `tests/test_voice.py`, `tests/test_isr.py` | Parser, brain and ISR tests (standard library only) |

## Try it now, no mic, no Arma

```
cd voice
python service.py --text --fake-arma --mistakes 2
```

`--coach 0|1|2`: coaching off, hints after you fumble twice (default), or hints every time.

Type calls like a JTAC: a full 9-line, then `readback correct`, wait for "in from the…", then `cleared hot` (or `abort abort abort`). With `--mistakes 2` the pilot sometimes reads back a wrong grid digit, friendlies distance or laser code, or skips the final attack heading. Fix it with `correction, line 6, grid …` or by restating the restrictions. The `[CAS]` lines (also written to `cas_log.txt`) record each mistake as caught or missed.

## Live (on the PC)

```
pip install faster-whisper sounddevice numpy keyboard
python service.py --piper C:\piper\piper.exe --voice C:\piper\en_US-ryan-medium.onnx --ptt "caps lock"
```

Whisper runs `small.en` on the CPU (int8), so Arma keeps the GPU. Phase 0 Test 9 measures the latency and FPS impact.

## Status

- Parser, brain, text mode: **done and tested** (35 tests).
- Live audio path: written, **not run** (needs your PC's mic).
- Arma side: extension link (`extension/src/cas.rs`, tested) and `arma/ai_cas/` SQF (written, not run in game).
- ISR mode (`--isr`, `isr.py`): **done and tested**.

## Tests

```
cd voice
python -m unittest discover tests -v
```

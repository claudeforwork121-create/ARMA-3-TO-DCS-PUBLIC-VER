# Voice service: AI CAS pilot

Push-to-talk → Whisper (CPU) → 9-line parser → pilot brain → Arma, with Piper speaking the pilot's replies. Design: `../docs/design/ai-cas-pilot.md`.

| File | What |
|---|---|
| `nineline.py` | Parser: spoken digits, NATO letters, grids, the 9-line, corrections, restrictions, brevity words |
| `brain.py` | Pilot state machine and mistake model (levels 0–3) |
| `service.py` | Push-to-talk, Whisper, Piper, UDP to Arma (127.0.0.1:49510 out, 49511 events in) |
| `coach.py` | Forgiving input: fillers, stutters, mid-call corrections, misheard brevity (fuzzy cleared hot is confirmed first), coaching hints |
| `talkon.py` | Sensor talk-on calls: slew from the crosshairs, describe, capture, reject, zoom, WHOT/BHOT/TV |
| `isr.py` | ISR drone operator: launch / orbit / slew / track / sparkle / snake / BDA / RTB (`--isr`) |
| `radio_fx.py` | How he sounds: Joe (Piper) through an oxygen mask, from a jet cockpit, over a radio, plus Betty |
| `stress.py` | How wound up he is, 0 to 1: rises with what happens in Arma, eases off over about a minute |
| `lines.py` | His wording: several phrasings per call by stress, swearing (switchable), "uh", self-corrections, radio numbers |
| `srs.py`, `opus.py` | The radio net: SRS client and Opus codec (`--srs`) |
| `tests/` | Parser, brain, ISR, coaching, stress, lines, sound and SRS tests |

## What you can say

Say letters in the military alphabet (Alpha, Bravo, ... "Lima Mike"); numbers digit by digit ("one six eight eight") or naturally ("two thousand one hundred feet"); "niner", "tree" and "fife" are fine. Fumbles, "uh"s and "correction" mid-call are fine too. If he can't make sense of you twice, he tells you how to say it.

**Tasking**
- 9-line: "Hog 11, Anvil, nine-line follows. IP Alpha, heading two seven zero, six point two, two thousand one hundred feet, two trucks, grid three eight Tango Lima Mike one two three four five six, laser one six eight eight, friendlies south eight hundred, egress north." Line 6 can also be "TRP three" / "TRP Charlie" or "talk-on". Line 7: "laser [code]", "smoke", "IR", "no mark". You can number the lines ("line one IP Alpha, line two ...") or send it in pieces.
- Restrictions: "final attack heading two four zero to three zero zero", "danger close".
- After his readback: "readback correct" / "good readback", or fix it: "line six, correction, grid ...". "Say again" makes him repeat it.
- If a lased run-in heading has him flying toward your position, he says so in the readback and asks for a heading off to the side. Restate line 2 with the new heading, or say "readback correct" to accept it as is.

**The run**
- "Continue", "laser on", "cleared hot", "continue dry".
- Stop it: "abort", "check fire", "terminate". Always answered, even when he's defending.
- After he's off: "re-attack".

**Talk-on** (line 6 "talk-on", then you see his pod on screen with Ctrl+T)
- "From your crosshairs, north three hundred", "slew west two hundred meters", "toward me five hundred", "away from me".
- "Slew to grid ...", "look at TRP three", "look at my position" / "on me".
- "Zoom in" / "zoom out", "white hot" / "black hot" / "switch to TV", "what do you see".
- "That's your target" / "capture that", or "not that one" / "wrong target".

**Any time**
- "Hold" / "holding", "RTB", "say status", "BDA".

**ISR drone nights** (`--isr`, callsign Overlord)
- "Launch", "orbit [grid / TRP / on me], radius two K, angels five" (or "at three thousand feet").
- "Slew to ...", "track", "sparkle", "snake", "stop", "BDA", "RTB".

## How he sounds

The pilot is Piper's **Joe** voice (`en_US-joe-medium`). On top of that:

- **Stress** (`stress.py`): a missile launch takes him to the top, a hit or incoming fire most of the way, a run partway. It holds while the danger lasts and then eases back over about a minute. Stressed, he talks faster with almost no pauses, a little higher (at most 6%), louder and more strained, slightly shaky, gasping between sentences and breathing out hard after the call.
- **Words** (`lines.py`): several ways to say each call, picked by stress; swearing when it's bad (`--swearing off` to keep it clean); now and then an "uh" or a spoken correction of a number when calm; numbers said like a pilot ("laser one six eight eight", "heading two seven zero", "three eight Tango, Lima Mike").
- **Behaviour**: a short pause before he answers you (shorter when stressed); flat out defending he sometimes says "stand by!" or doesn't answer at all, but he always answers an abort; when he's back down after a missile, one dry remark about it.
- **Calls from Arma**: taking fire (and from where: "the treeline north of the target"), hit (which engine), your smoke near the target, the missile defense ending ("clean" or "damaged"), signal quality.
- **Sound** (`radio_fx.py`): oxygen-mask tone, regulator hiss and exhale valve; breaths shaped by his own vocal tract; engine and wind behind him (louder when he's working hard); missile-warning tone and flare thumps while defending; G-strain grunts when he breaks; keying late and overdriving the mic when stressed; a weak signal (distance, terrain) adds noise and dropouts.
- **Betty**: the jet's voice warnings in his headset, heard behind him: "Warning, warning" (missile, hit), "Pull up" (defending low), "Altitude, altitude" (gun-run pull-off), "Engine fire left/right", "Bingo, bingo". Generated with Piper's `en_US-amy-medium`; your own clips replace her: put `warning.wav`, `altitude.wav`, `pull_up.wav`, `fire_left.wav`, `fire_right.wav`, `bingo.wav` (16-bit WAV) in `%LOCALAPPDATA%\LongHaul\betty\`. Those stay on your PC, not in the repo.

`--fx off` gives the plain voice with a simple radio filter (also what you get if numpy/scipy are missing).

## On the radio net (SRS)

He can live on a real SRS frequency instead of your speakers. That way the DCS pilot, the Arma players and he all hear each other (docs/design/radio-srs.md, step R2):

```
python service.py --voice ...\en_US-joe-medium.onnx --srs 192.168.1.20 --srs-freq 251.0 --srs-mod AM --ptt none
```

- **His replies** go out on that frequency.
- **Anything keyed on it goes to Whisper**, so you talk to him with your normal SRS push-to-talk. Whisper gets each transmission once the sender lets go.
- **EAM password:** add `--srs-password <blue password>` if the server uses External AWACS Mode.
- **Keyboard PTT:** keep it as well with `--ptt "caps lock"`.
- **Needs libopus:**
  - Linux: libopus0.
  - Windows: `pip install discord.py` brings one, or set `OPUS_DLL` to an `opus.dll`.
  - Check with `python opus.py`.
- **Files:** `srs.py` (the protocol, stdlib only), `opus.py`, `tests/test_srs.py`.
- **For Arma players:** `radio_app.py` is the first players' radio (step R3): one radio on one frequency, hold a key to talk, and everyone on the frequency plays on your speakers.

  ```
  python radio_app.py --srs 192.168.1.20 --name "VOODOO 21" --freq 40.4 --mod FM --ptt "caps lock"
  ```

  Type a new frequency (or `am`/`fm`) and Enter to retune. It doesn't follow the game yet; that's R4.
- **Status:** untested against a real SRS server so far.

## Try it now, no mic, no Arma

```
cd voice
python service.py --text --fake-arma --mistakes 2
```

`--coach 0|1|2`: coaching off, hints after you fumble twice (default), or hints every time.

Type calls like a JTAC: a full 9-line, then `readback correct`, wait for "in from the…", then `cleared hot` (or `abort abort abort`). With `--mistakes 2` the pilot sometimes reads back a wrong grid digit, friendlies distance or laser code, or skips the final attack heading. Fix it with `correction, line 6, grid …` or by restating the restrictions. The `[CAS]` lines (also written to `cas_log.txt`) record each mistake as caught or missed.

## Live (on the PC)

```
pip install faster-whisper sounddevice numpy scipy keyboard piper-tts
python service.py --voice C:\piper\voices\en_US-joe-medium.onnx --betty-voice C:\piper\voices\en_US-amy-medium.onnx --ptt "caps lock"
```

Whisper runs `small.en` on the CPU (int8), so Arma keeps the GPU. Phase 0 Test 9 measures the latency and FPS impact.

## Status

- Parser, brain, text mode, stress, lines, sound: **done and tested** (87 tests); CI renders the full voice on Windows.
- Live audio path: written, **not run** (needs your PC's mic).
- Arma side: extension link (`extension/src/cas.rs`, tested) and `arma/ai_cas/` SQF (written, not run in game).
- ISR mode (`--isr`, `isr.py`): **done and tested**.

## Tests

```
cd voice
python -m unittest discover tests -v
```

# AI CAS Pilot and ISR Drone: Design

Version 0.1, 16 Dec 2026. Built 16 Dec 2026: voice side and extension link tested, Arma side (`arma/ai_cas/`) written, not yet run in game. Companion to `docs/design/bridge.md`.

## 1. Goal and scope

A voice-controlled AI pilot inside Arma 3 for the solo JTAC. You talk on the radio the way you would to a human pilot: check-in, 9-line, talk-on, cleared hot. The AI reads back, flies scripted attacks and makes realistic mistakes you have to catch. On nights your buddy flies DCS, the same system flies your ISR drone instead.

**Scope limits, kept on purpose:**

- Everything runs as a game mod. The only things it can act on are Arma units, through SQF. It has no links to real devices, real map feeds, TAK or Cursor on Target.
- Calls use the public 9-line and talk-on format (JP 3-09.3), the same as the rest of the training set.
- Weapon behavior comes from the game's configs (RHS, ACE, vanilla), not real-world data.

## 2. Modes

| Night | Who flies CAS | What the AI does | What runs on your PC |
|---|---|---|---|
| Solo | AI pilot in Arma (RHS A-10A) | CAS pilot | Arma, voice service |
| Buddy | Your buddy in DCS, through the bridge | ISR drone in Arma, at your unlocked tier | Arma, bridge, voice service |

DCS never runs on your PC. Hardware is an RTX 5070 12 GB, a Ryzen 7 7800X3D and 32 GB of DDR5, at 1440p. The voice service runs on the CPU so Arma keeps the GPU.

## 3. Architecture

```
mic ─PTT─> [voice service, Python]                          [Arma 3]
            Whisper (CPU) ─> parser ─> pilot brain ─UDP─> bridge extension ─> ai_cas SQF ─> AI aircraft / drone
            Piper (CPU) <──── replies ─────────────<─UDP─<  events: IN, off, impact, BDA, threat
speaker / ACRE2 <─┘
```

### 3.1 Voice service (`voice/`, Python 3.10+)

- **Push-to-talk:** a global hotkey (default: a spare key or a HOTAS button). The service records only while it's held. Its key is separate from ACRE2's PTT so you can say something on the net without talking to the AI. Option: tie it to the ACRE2 PTT for your CAS net. **VERIFY**
- **Speech to text:** faster-whisper, `small.en` int8 on the CPU, with an initial prompt that primes it with brevity words, call signs and the NATO alphabet. Target: 1.5 s or less from releasing PTT to text, with Arma running.
- **Number cleanup:** a pass before parsing that turns "niner", "tree", "fife", "decimal" and digit-by-digit grids into plain numbers.
- **Parser:** a strict grammar (section 4). No LLM. An unclear field produces a "say again" for that field. It never guesses.
- **Pilot brain:** the state machine (section 5) and mistake model (section 6).
- **Text to speech:** Piper, one offline voice per call sign, with a band-pass "radio" filter. Routed into ACRE2 if possible; otherwise played straight through with the filter. **VERIFY**
- **Changed 23 Dec 2026:** radios move to SRS ([radio-srs.md](radio-srs.md)). The voice service becomes an SRS client: Piper output goes out on the CAS net as Opus, and the JTAC's voice on that net comes in to Whisper. The separate AI-pilot PTT key is then not needed. ACRE2 routing (and Phase 0 Test 14) apply only until step R2 is done. **R2 written 23 Dec** (`--srs`, see `voice/README.md`); not yet run against a real SRS server.
- **Link to Arma:** JSON over local UDP through the existing bridge extension, with new message types (section 9).

### 3.2 Arma side (`arma/ai_cas/`)

- `ai_cas_init.sqf`: spawns the aircraft or drone, holds it, receives tasks, sends events.
- `ai_cas_attack.sqf`: scripted attack runs (section 7).
- `ai_cas_isr.sqf`: drone orbits, sensor slew, track and sparkle (section 8).
- Logs `[CAS]` lines to the RPT for `score.py`.

## 4. Call grammar

Formats follow JP 3-09.3. The parser accepts the standard words and order, plus common variations.

### 4.1 Check-in (pilot to JTAC)

Pilot: call sign, mission number, position and altitude, aircraft and weapons, time on station, capabilities (TGP, laser codes), abort code. You answer with "authenticate" (optional), the situation update and the game plan.

### 4.2 Game plan

- **Type of control:** "Type 1", "Type 2" or "Type 3".
- **Method of attack:** "bomb on target", "bomb on coordinate", "laser".
- **Ordnance and effects:** "one GBU-12", "guns", "rockets".
- **Interval:** for multiple aircraft (not used in v1, which has a single ship).

### 4.3 9-line

| Line | Field | Accepted |
|---|---|---|
| 1 | IP / BP | Named IP from `config/ops_graphics.json`, or a grid |
| 2 | Heading from IP to target, offset | "heading 270", "offset left/right" |
| 3 | Distance from IP to target | nautical miles (or km, noted) |
| 4 | Target elevation | feet MSL |
| 5 | Target description | free text, kept for the readback |
| 6 | Target location | MGRS 6/8/10 digit, or "TRP x" |
| 7 | Type mark / laser code | "laser 1688", "smoke", "IR", "no mark" |
| 8 | Friendlies | direction and distance from the target |
| 9 | Egress | direction, or "egress to IP" |

**Remarks and restrictions:** final attack heading ("FAH 240 to 300"), laser-to-target line, danger close, ordnance restrictions, time on target or time to target.

### 4.4 Brevity words the brain understands

cleared hot, continue, continue dry, abort (×3), say again, read back correct, correction, line X correction, contact, tally, no joy, visual, captured, spot, laser on, lase, terminate, shift, sparkle, snake, stop, IN from the <direction>, off <direction>, BDA, re-attack, push, hold, check fire.

## 5. Pilot brain (state machine)

```
OFF_STATION → CHECK_IN → HOLDING → AWAIT_9LINE → READBACK → AWAIT_CORRECT
   → TALK_ON (Type 2/3 or no mark) → INBOUND → IN_CALLED → [CLEARED | ABORTED | DRY]
   → OFF → BDA → HOLDING (re-attack) | RTB (fuel, weapons, time on station)
```

- **Timers:** time on station, fuel (shortens with afterburner and low passes), weapons remaining.
- **Readback:** lines 4, 6 and 8 plus the restrictions (the standard minimum readback). Lines 1–3, 5, 7 and 9 only if asked.
- **Talk-on:** answers each reference ("contact the river bend", "contact the compound with the red roof"). It may report "no joy" and ask for another reference. Success comes from the scripted sensor check (line of sight plus distance to what you described).
- **Clearance rules:** the pilot never releases without "cleared hot" after its "IN" call. If the clearance comes too late, it goes dry and calls "off dry".
- **Abort:** cancels the run at once in any state, pilot answers "aborting".

## 6. Mistake model

Mistakes happen during readback and execution, not during the flying itself. Each mission has a setting: 0 (perfect), 1 (rare, the default), 2 (sloppy), 3 (bad day).

| Mistake | When | What you have to do |
|---|---|---|
| Wrong digit in the line 6 readback | readback | "Correction, line 6…" |
| Wrong friendlies distance or direction | readback | Correct it |
| Missed restriction (FAH) | readback | Restate the restriction |
| Late "IN" call | inbound | Don't clear without the "IN" call; the run goes dry |
| IN from the wrong heading | inbound | Abort |
| Wrong laser code set | before the run | Catch it in the readback; otherwise the bomb misses the spot |
| No joy after talk-on | talk-on | Use another reference or a mark |
| Wrong target captured | talk-on | Catch "contact the white truck" when you meant the tan one |

Per mission, the log records each mistake made, whether you caught it, and how many seconds it took. An uncaught mistake that hits the wrong spot counts as a fratricide or collateral fail in `score.py`.

## 7. Scripted attacks

Arma's stock jet AI flies high and stiff, handles terrain poorly at low level, ignores attack headings and hunts targets on its own. So:

- **No free targeting.** The aircraft's combat mode stays BLUE, with auto-targeting turned off, until "cleared hot". After release it goes back to holding.
- **Geometry from the 9-line.** The IP, run-in heading, release point (from weapon and altitude) and egress become waypoints, following the same pattern as the vanilla Close Air Support module's scripted passes.
- **Deliveries:**
  - **LGB on your laser:** the most reliable. The aircraft releases on a laser target matched to the code. **VERIFY** that RHS bombs follow an ACE laser spot when dropped by AI.
  - **LGB, self-lased:** when there's no ground laser, the script puts the spot on the line 6 point.
  - **Dumb bombs:** high-angle release from medium altitude, aimed by the script.
  - **Gun:** a scripted aim point on the cleared target or point. It looks less natural on an empty point.
  - **Rockets:** like the gun, from a shallower dive.
- **Abort:** the script cancels the run itself, without waiting for the AI.
- **Threats:** on a SAM or MANPADS launch it flares, breaks and egresses to the IP, then calls "defending, off" and is ready to re-attack after a delay. It's crude, but it won't wander off.
- **Low level:** minimum height above the ground is enforced in the script. Prefer medium-altitude deliveries in valleys.
- **BCE:** check what Better CAS Environment already does for AI aircraft before building any of this. Use it where it covers a piece. **VERIFY**

### Expected performance

| Area | Expectation |
|---|---|
| LGB with your laser | Reliable |
| Final attack heading respected | Reliable (scripted) |
| Holding, IP, timeline | Reliable |
| Radio realism | High (pilot brain) |
| Low-level passes | Shaky; possible terrain hits |
| Gun on an empty point | Works, looks scripted |
| Threat reaction | Crude but bounded |
| Voice reply latency | About 1–2 s |
| IP to impact | About 20–40 s |
| Creativity | None beyond the mistake model |

## 8. ISR drone (buddy nights, and solo as a support asset)

Tied to the Bivouac progression (`arma/progression/`). The ISR ladder replaces the old single "MQ-9 → ISR call-in".

| Tier | Drone | Range / time on station | Sensor | Laser |
|---|---|---|---|---|
| 0 (start) | RQ-11 Raven, hand-launched, you recover it | about 10 km / short | day + IR | no |
| 1 | ScanEagle | longer orbit | better zoom | no |
| 2 | RQ-7 Shadow | longer range | day + IR | spot (marking only) |
| 3 | MQ-9, built from the 5 parts | long | FLIR | designation |

- **Models:** which mod provides each one (RHS, vanilla, RKSL) is unconfirmed. Any missing tier uses the nearest model with that tier's limits. **VERIFY**
- **Voice tasks:** "orbit grid…, radius…, altitude…", "slew to TRP 3", "track the truck", "sparkle", "snake", "stop", "BDA", "RTB".
- **Range and battery are enforced.** Going past the range drops the link and the drone comes home.
- **Feed:** shown in cTab as a UAV feed.
- **Progression:** every reward that was an MQ-9 part now also moves the ISR tier up one step.

## 9. New bridge messages

```json
{"t":"cas_task","id":"...","phase":"9line","ip":"...","hdg":270,"dist_nm":6.2,"elev_ft":2100,
 "tgt":"...","grid":"...","mark":{"type":"laser","code":1688},"friendlies":{"dir":"S","m":800},
 "egress":"N","restr":{"fah":[240,300]}}
{"t":"cas_cmd","cmd":"cleared_hot|abort|continue_dry|hold|push|rtb"}
{"t":"cas_event","ev":"in|off|release|impact|defending|bingo","data":{...}}
{"t":"isr_task","cmd":"orbit|slew|track|sparkle|snake|stop|rtb","data":{...}}
```

## 10. Scoring

`[CAS]` RPT lines: 9-line time, number of corrections, mistakes caught or missed, clearance timing, distance from impact to target, friendly distance, abort timing. Added to `score.py` and the scores history, so the AI and human pilots are graded the same way.

## 11. New Phase 0 tests (once the PC is back)

| Test | Checks |
|---|---|
| 9 | Whisper `small.en` on the CPU with Arma running: latency, accuracy on 20 recorded 9-lines, FPS hit |
| 10 | AI LGB release on an ACE laser spot (RHS A-10A, GBU-12) |
| 11 | Scripted run at low and medium altitude over Gori terrain: terrain clearance, FAH accuracy |
| 12 | BCE review: what it already does for AI aircraft |
| 13 | ISR models in the mod set: Raven, ScanEagle, Shadow, MQ-9 and their cameras in cTab |
| 14 | Piper output through ACRE2 |

## 12. Build order

1. Parser and grammar with tests (works without Arma; recorded audio plus text fixtures).
2. Pilot brain and mistake model, tested against a fake Arma.
3. Voice service glue: PTT, Whisper, Piper.
4. Bridge message types.
5. Arma SQF: holding, then LGB on laser, then the other deliveries, then abort and threats.
6. ISR ladder and the progression hook.
7. Scoring.
8. Phase 0 tests 9–14 on the PC, then tuning.

## 13. Not in v1

- Multi-ship flights and stacks.
- AI flying in DCS (DCS never runs on your PC).
- LLM-based free conversation. The grammar comes first; a loose-phrasing layer can be considered later.

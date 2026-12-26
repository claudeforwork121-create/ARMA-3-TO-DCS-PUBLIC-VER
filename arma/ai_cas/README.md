# AI CAS pilot and ISR drone (Arma side)

Design: `../../docs/design/ai-cas-pilot.md`. Voice side: `../../voice/`.

| File | What |
|---|---|
| `ai_cas_init.sqf` | Spawns and holds the jet, flies the 9-line as a scripted attack run, sends events back to the voice service, logs `[CAS]` |
| `ai_cas_sensor.sqf` | The pilot's targeting pod: talk-on slews, "what do you see" descriptions, capture (with the wrong-capture mistake), zoom and WHOT / BHOT / TV |
| `ai_cas_view.sqf` | **Ctrl+T** on your screen: picture-in-picture of the pilot's pod (or the drone camera) with crosshairs, grid, range and bearing from you. Ctrl+Shift+T = bigger |
| `ai_cas_isr.sqf` | ISR drone ladder (Raven → ScanEagle → Shadow → MQ-9), orbit / slew / track / sparkle / snake / BDA / RTB, logs `[ISR]` |

```
mic → voice/service.py ──UDP 49510──> bridge_x64.dll (cas_* commands) ──"cas" callback──> ai_cas SQF ──> jet / drone
                     <──UDP 49511───                                  <──"cas_send"─────
```

The DCS bridge isn't needed. Only the extension DLL has to be loaded.

## Setup

1. `@bridge` with the newest `bridge_x64.dll` (it has the `cas_*` commands), BattlEye off.
2. Copy this folder into the mission. `init.sqf`:
   ```sqf
   [] execVM "ai_cas\ai_cas_init.sqf";
   [] execVM "ai_cas\ai_cas_isr.sqf";      // optional, for buddy nights
   [] execVM "ai_cas\ai_cas_view.sqf";     // the pod view on your screen
   ```
   `tools\pc_setup.ps1 -AiCas` does both steps.
3. Optional: a map marker named `aicas_hold` sets where the jet orbits (default: 9 km south of you).
4. Start the voice service: `python voice\service.py` (solo, jet) or `python voice\service.py --isr` (buddy nights, drone).

## What the jet does

- **Holding:** loiters at 3,500 m above ground around the hold point. Combat mode BLUE and targeting off, so it never picks its own targets.
- **Push** (after your readback is correct): the AI flies to a point behind the IP. From the IP, the script flies the run on **your line 2 heading exactly** (heading and distance from the IP, per the 9-line). It calls **IN**, **ten seconds**, then **spot / no spot** for a laser mark.
- **Release:** only if you said **cleared hot** after its IN call. Otherwise it passes dry. **Abort** stops the run at once.
- **Weapon:** a laser mark means a GBU-12; anything else means a Mk-82. Gun if the task asks for it. The campaign can limit which ones it has (`aicas_allowed`).
- **Accuracy:** game-tuned errors in `aicas_cfg` (`err_lgb_spot` 3 m, `err_lgb_nospot` 60 m, `err_bomb` 25 m, `err_gun` 12 m). A wrong laser code (a pilot mistake you missed) means no spot and a 60 m miss.
- **Threats:** an incoming missile makes it flare, break, call "defending" (with the missile's direction and its height), say "clean" or "damaged" 15 s later and go back to holding after 45 s.
- **Check-in time:** when the jet spawns (or the voice asks with `check_in`) it sends `station` with the Arma clock (`now`) and the military time it has to leave (`until`, from `tos_min`, allowing for a sped-up day); the pilot checks in "on station until fifteen thirty". The ISR drone's `up` event carries `until` the same way.
- **What the voice hears** (for realistic calls): every event carries `sig` (radio signal from distance and terrain between you and the jet); `taking_fire` with where the shooter is ("the treeline north of the target", checked every 1.5 s from enemy rounds near the jet); `hit` with which engine; `smoke` when a smoke grenade is within 500 m of line 6 during a run; `low_alt` on a gun-run pull-off (Betty's altitude call). First-run check: shoot at the jet with an enemy AA gun and watch for `taking_fire` in the RPT.
- **Time on station:** 40 min, then "bingo" and RTB.
- **Stores and Winchester:** each sortie carries the campaign step's loadout (loadout sheets A10C2-LO-08 to LO-10): gun only (op3), gun + 4 GBU-12 (op8), gun + 4 GBU-12 + 6 Mk-82 (op12); without the campaign, the last one. A gun run counts as one of 8. When a kind runs out the pilot calls "Winchester GBUs, still have …"; a task asking for a kind that's gone gets "I'll bring … instead". Out of everything: "Winchester, RTB to rearm, back in 20 minutes" (`rearm_min`), then a fresh jet checks back in. On an aircraft with a dynamic loadout the bombs also show on its pylons (AIM-9 and pod pylons are kept) and come off one by one as they're dropped.

## Sensor talk-on (with the pod on your screen)

Press **Ctrl+T** to see the pilot's pod. Put **talk-on** in line 6 of the 9-line, and the pilot says "ready for talk-on". Then:

| You say | Pod does | Pilot says |
|---|---|---|
| "from your crosshairs, north three hundred" | moves 300 m north | what's under the crosshairs now, and what's nearby ("a truck 40 meters east") |
| "toward me two hundred" / "away from me" | moves along the line to you | same |
| "slew to TRP 3" / "grid …" / "look at my position" | jumps there | same |
| "what do you see" | | describes it |
| "zoom in" / "zoom out", "white hot" / "black hot" / "TV" | changes the picture | "copy" |
| "that's your target" | captures the closest vehicle or person (or the point) | "captured, a truck, grid …", then the readback |
| "negative, wrong one" | captures the next one | "copy, re-looking" |

The pilot can **capture the wrong thing** (mistake model, like a wrong readback). You catch it on the pod view before "readback correct". If you don't, he attacks what he captured. No joy happens too: if terrain blocks his view, he says so.

## When you fumble

- "uh", "um", stutters ("cleared, cleared hot") and mid-call fixes ("heading two seven zero, correction, two niner zero") are cleaned up before parsing.
- A 9-line can come in pieces: he asks for the missing lines and tells you what each one is.
- Misheard brevity is matched by sound. "Clear hot" gets **"confirm cleared hot?"**, and nothing drops until you say "affirm" or "cleared hot". A garbled abort aborts at once.
- After two unusable calls in a row, he tells you what he expects next for where you are (holding, readback, inbound, in, talk-on).
- `--coach 0` turns the hints off, and `--coach 2` gives them every time. Every fumble is logged for the debrief.

## First-run checks (untested in game)

1. RPT shows `[CAS]|…|INIT|ext=…;start=ok: AI CAS link on udp 49510;aircraft=<class>`, then `SPAWN` with three ammo classes. An empty ammo class = edit `aicas_cfg` (`lgb` / `bomb` / `gun`).
2. The jet orbits the hold point (map: look for it, or `getPos aicas_plane` in the debug console).
3. Text mode first: `python voice\service.py --text`. Type a 9-line on a grid near you, `readback correct`, wait for "in from the …", `cleared hot`.
4. **VERIFY** `BIS_fnc_gridToPos` turns your 6-digit grid into the right spot. In the debug console: `["123456"] call BIS_fnc_gridToPos`, then compare with the map.
5. **VERIFY** the laser: lase the target with an ACE designator on 1688 before "ten seconds". The jet should say "spot", and the RPT `RELEASE` line should say `spot=true`.
6. Watch the run: smooth flight on the right heading, release about 2.9 km before the target at 1,500 m. If it stutters, raise the game FPS or lower `run_speed`.
7. Pod view: Ctrl+T. The picture should follow the crosshairs; if it's black, turn on Options > Video > PiP. **VERIFY** the thermal look: the numbers in `aicas_pipMode` (0 TV, 2 white hot, 7 black hot) are setPiPEffect modes, so swap them if white hot shows as something else.
8. Talk-on: 9-line with "talk-on" in line 6, then "from your crosshairs, north two hundred", "what do you see", "that's your target".
9. Debrief: `python tools\cas_score.py <rpt> --voice-log voice\cas_log.txt`.
10. **VERIFY** the pylons: the RPT `LOADOUT` line lists `pylon:countxkind` (for example `3:1xlgb 4:1xlgb`). Empty `pylons=` means the aircraft class has no dynamic loadout or no magazine with the configured ammo; the counts still work, the bombs just don't show. Look at the jet: GBU-12s / Mk-82s on the pylons, AIM-9s and pod still there.
11. Drop everything: each release logs `STORES`, the last of a kind logs `WINCHESTER`, and with nothing left `REARM`; after `rearm_min` a new `SPAWN` and the "back on station" call.

## ISR first-run checks

1. `python voice\service.py --text --isr`, then `Overlord, launch`. RPT: `[ISR]|…|up|tier=…;model=…;class=…`.
2. `orbit grid …` / `slew TRP 3` / `track` / `sparkle` (Shadow and up; NVGs on to see the beam) / `BDA` / `RTB`.
3. **VERIFY** which drones your mods have. The self-test lists the class chosen for each tier. RKSL's MQ-9 should be found by name.
4. Tier: from your Bivouac MQ-9 parts, or the campaign (`isr_cfg set ["tier", 2]` to force one).

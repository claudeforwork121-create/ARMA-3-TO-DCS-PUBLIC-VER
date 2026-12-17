# AI CAS pilot and ISR drone (Arma side)

Design: `../../AI CAS Pilot Design.md`. Voice side: `../../voice/`.

| File | What |
|---|---|
| `ai_cas_init.sqf` | Spawns and holds the jet, flies the 9-line as a scripted attack run, sends events back to the voice service, logs `[CAS]` |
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
- **Threats:** an incoming missile makes it flare, break, call "defending" and go back to holding after 45 s.
- **Time on station:** 40 min, then "bingo" and RTB.

## First-run checks (untested in game)

1. RPT shows `[CAS]|…|INIT|ext=…;start=ok: AI CAS link on udp 49510;aircraft=<class>`, then `SPAWN` with three ammo classes. An empty ammo class = edit `aicas_cfg` (`lgb` / `bomb` / `gun`).
2. The jet orbits the hold point (map: look for it, or `getPos aicas_plane` in the debug console).
3. Text mode first: `python voice\service.py --text`. Type a 9-line on a grid near you, `readback correct`, wait for "in from the …", `cleared hot`.
4. **VERIFY** `BIS_fnc_gridToPos` turns your 6-digit grid into the right spot. In the debug console: `["123456"] call BIS_fnc_gridToPos`, then compare with the map.
5. **VERIFY** the laser: lase the target with an ACE designator on 1688 before "ten seconds". The jet should say "spot", and the RPT `RELEASE` line should say `spot=true`.
6. Watch the run: smooth flight on the right heading, release about 2.9 km before the target at 1,500 m. If it stutters, raise the game FPS or lower `run_speed`.
7. Debrief: `python tools\cas_score.py <rpt> --voice-log voice\cas_log.txt`.

## ISR first-run checks

1. `python voice\service.py --text --isr`, then `Overlord, launch`. RPT: `[ISR]|…|up|tier=…;model=…;class=…`.
2. `orbit grid …` / `slew TRP 3` / `track` / `sparkle` (Shadow and up; NVGs on to see the beam) / `BDA` / `RTB`.
3. **VERIFY** which drones your mods have. The self-test lists the class chosen for each tier. RKSL's MQ-9 should be found by name.
4. Tier: from your Bivouac MQ-9 parts, or the campaign (`isr_cfg set ["tier", 2]` to force one).

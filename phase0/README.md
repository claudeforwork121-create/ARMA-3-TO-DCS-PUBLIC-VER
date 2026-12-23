# DCS ↔ Arma 3 Bridge: Phase 0

Small tests that answer the open questions in the design doc before any real bridge code depends on them. Each test is independent: do them in any order, one evening at a time. Fill in the results table at the bottom and paste it back to Claude.

**Every test runs twice: once with the A-10C II, once with the AH-64D.** A pass on one aircraft says nothing about the other (different weapons, a helicopter flies low and slow, the Apache's gun and TADS need calibration). The results table has a column for each; a blank cell is a test not yet done, not a pass. How to run each test per aircraft is in its section. The full list of everything that is tested, offline and in game, is `docs/test-matrix.md`; what each failure means and where to look is `docs/failure-points.md`.

```
phase0/
  dcs/Hooks/ArmaBridge_Test1_State.lua      Test 1  (DCS hook)
  dcs/Missions/ArmaBridge_Test2_Weapons.lua Test 2  (DCS mission script)
  dcs/Missions/ArmaBridge_Test3_Laser.lua   Test 3  (DCS mission script)
  dcs/Missions/ArmaBridge_Test8_Strobe.lua  Test 8  (DCS mission script; night; IR strobe)
  dcs/Missions/ArmaBridge_Test13_Mirror.lua Test 13 (DCS mission script; mirrored Arma units move smoothly?)
  arma/bridge_fnc_orient.sqf                shared helper for Tests 4-7
  arma/test4_proxy_smooth.sqf               Test 4
  arma/test5_aa_lock.sqf                    Test 5
  arma/test6_extension.sqf                  Test 6
  arma/test7_ctab_bft.sqf                   Test 7  (cTab tablet)
  extension/                                Test 6  (Rust → bridge_x64.dll)
  tools/fake_dcs.py                         Test 6  (pretends to be DCS)
```

---

## DCS tests

All DCS paths are under `%USERPROFILE%\Saved Games\DCS\` (or `DCS.openbeta` if you run the beta). Logs: `Logs\dcs.log`, search for `ARMABRIDGE`.

### Test 1: Which Lua state reaches the mission? (5 min)

1. Copy `ArmaBridge_Test1_State.lua` into `Scripts\Hooks\` (create the folder if needed).
2. Start any mission. After about 5 s you should see one or two "hello" messages on screen and a summary line.
3. Copy every `ARMABRIDGE` line from `dcs.log`.
4. Delete the file from `Scripts\Hooks\` afterwards.

Answers: whether `'server'` or `'mission'` (or both) works, whether the outbox read-back works, whether LuaSocket loads in hooks.

### Test 2: Weapon tracking and exact weapon names (20 min)

1. Mission Editor, Caucasus. **A-10C II run:** mixed load: GBU-12, Mk-82, GBU-38, Mavericks, APKWS/Hydras, a CBU if you have one, and the gun. **AH-64D run (this is plan Test 9):** Hellfire K and L, Hydra M151, M229, M257 (illumination), M156 or M259 (smoke), M274 (training), and the gun.
2. A few ground targets on flat ground.
3. Triggers tab: new trigger, type **MISSION START**, no condition, action **DO SCRIPT FILE** → `ArmaBridge_Test2_Weapons.lua`.
4. Fly it. Drop or fire every weapon type at least once, then fire the gun.
5. Copy every `ARMABRIDGE T2` line from `dcs.log`.

Answers, for each aircraft: whether each weapon is tracked to impact (`IMPACT` line with a small `lastAGL`), the exact DCS weapon names for the weapon map (compare with `core/tests/aircraft_weapons.rs`, which assumes them), and whether gun start/stop events fire.

### Test 3: Scripted laser guides a real GBU-12 (30 min)

1. Mission Editor, Caucasus. **A-10C II run:** GBU-12s, bomb laser code left at **1688**. **AH-64D run (plan Test 10):** Hellfire K, missile code set to **1688** (the Apache can't designate 1711-1788, but receives 1688 fine); fire LOAL or LOBL on the scripted spot.
2. Place and name these units exactly:
   - `TARGET`: a red vehicle on flat ground.
   - `JTAC_LOS`: blue infantry 2–5 km away with a clear view of TARGET.
   - `JTAC_NOLOS`: blue infantry behind a hill or ridge, no view of TARGET.
3. Trigger: MISSION START → DO SCRIPT FILE → `ArmaBridge_Test3_Laser.lua`.
4. In flight: **F10 → Bridge Test 3**.
   - **Lase (LOS proxy)**: A-10: TGP LSS on 1688, spot found? Drop a GBU-12. Apache: TADS LST on 1688, spot found? Fire a Hellfire. Hit?
   - **Lase (NO-LOS proxy)**: same again.
   - **Shift spot 50 m N** while a bomb is falling: does the bomb follow?
   - **IR pointer on/off** at night with NVGs: visible?
   - **Green smoke**: visible on the target?

Answers, for each aircraft: whether a scripted laser guides its laser weapon, and whether the stand-in JTAC needs line of sight (it decides how the bridge places that unit).

---

### Test 13: Mirrored Arma units on the pod (15 min, DCS only)

Do Arma soldiers and vehicles move smoothly in DCS, or stop and start? The bridge steers each one with a new route twice a second toward where Arma says it will be in 1.5 s. This plays a fake soldier (walk, run, stop on a 40 m square) and a fake car (150 m circle) through the real `bridge_ms.lua` code.

1. Mission Editor: your aircraft within 3 km of a flat open area; a trigger zone named `MIRROR_TEST` there.
2. Triggers: MISSION START → DO SCRIPT FILE → `dcs/bridge_ms.lua`, then a second one → `ArmaBridge_Test13_Mirror.lua`.
3. **Run it in each aircraft** (A-10C: targeting pod; AH-64D: TADS). Watch both units on the sensor for 3 minutes. Every 10 s the screen shows each unit's average and worst distance from its Arma track, and how many times it had to be re-spawned (a visible jump).
4. Report: those numbers, whether the walk looked continuous, and any `unit type ... failed` line in `dcs.log`.

If they stutter, try `unit_retask_s` 1.0 and `unit_lead_s` 2.5 in both `bridge_ms.lua` and `bridge_cfg` (fewer, longer routes), and run it again.

### Test 14: Calibration for each aircraft (20 min each, DCS only)

The bridge reads the Apache's gun turret and TADS, and tries the A-10's targeting pod, from model values whose numbers DCS doesn't publish. This finds them.

1. In `Saved Games\DCS\Scripts\ArmaBridgeExport.lua` set `CAL.calibrate = true`.
2. Follow steps 2-5 in the file's header in each aircraft (A-10C II: sight and laser only; AH-64D: turret, sight and laser).
3. `Saved Games\DCS\Logs\ArmaBridgeTurret.log`: its first line is the DCS version; copy it into that aircraft's `calibrated_for`. The values that move only during a step are the numbers for that step.
4. If nothing moves while you slew the A-10's pod, its line of sight can't be read from DCS: write that in the table. The A-10 then still works for everything else; it just can't put its own laser spot into Arma, and `ArmaBridgeExport.log` says so.
5. Set `CAL.calibrate = false`. First-night jobs 17 and 18 and a live sortie check the result.

### Test 8: Scripted IR strobe on the JTAC (30 min, DCS only, night)

Decides whether the bridge can show "this is where the JTAC is" to a pilot on NVGs (Volume 10 §7, §11). It needs only DCS.

1. Mission Editor, Caucasus, **night**, low moon. Player A-10C II with NVGs.
2. Place a blue infantry unit on open flat ground **9 km (5 nm)** from the start point. Name it exactly `STROBE_JTAC`.
3. Trigger: MISSION START → DO SCRIPT FILE → `ArmaBridge_Test8_Strobe.lua`.
4. In flight: **F10 → Bridge Test 8**. Try each item and note how far out you can see it:
   - **Flash, beam up 120 m** (the bridge default)
   - **Flash, beam up 400 m**
   - **Flash, ground dot 15 m away** (fallback)
   - **Steady, beam up 120 m**
   - **Range to JTAC** prints the distance so you can write the ranges down.
5. Answer: seen at 2 / 5 / 10 nm? Looks like a flash or a flicker? Visible **without** NVGs? Visible in the LITENING? Does "ground dot" look like a pointer spot (it must not be mistaken for a target mark)? Any `createInfraRed FAILED` in `dcs.log`?

If "beam up" does not draw, set `strobe_geom = "ground"` in `B.cfg` of `dcs/bridge_ms.lua` and brief the pilot that the strobe is a flashing dot at the JTAC, never the steady SPARKLE on the target.

---

## Arma tests

Use the Eden editor: a new single-player mission on any terrain (Altis is fine), one BLUFOR player in open ground. Save the mission, then copy the `arma\*.sqf` files into its folder (`Documents\Arma 3 - Other Profiles\<you>\missions\<name>.<map>\` or `Documents\Arma 3\missions\...`). Play in preview, press **Esc** for the debug console.

### Test 4: Is a local proxy jet smooth? (15 min)

Debug console, **LOCAL EXEC**:

```sqf
BT4_sim = false; [] execVM "test4_proxy_smooth.sqf";
```

A Wipeout circles you (2 km radius, 500 m above ground). The script fakes jittery 30 Hz updates with 5% packet loss. The hint shows how far the displayed jet is from where it really is. Watch for a minute, then `BT4_stop = true;` and run again with `BT4_sim = true;`.

**Run it for both aircraft:** `BT4_heli = false` (default, the A-10 stand-in circling 2 km at 150 m/s, 500 m up) and `BT4_heli = true` (the Apache stand-in, RHS AH-64D if loaded, 600 m at 35 m/s, 40 m up: low and slow is where jitter shows). Another class: `BT4_userClass = "<classname>";` (Eden: right-click the unit → Find in Config Viewer).

Answers: average/max error, whether it looks smooth, whether the gear moves (toggled every 10 s), whether there's engine sound, each for sim false and sim true.

### Test 5: Can AA lock a scripted jet? (20 min)

Test without ACE first. Debug console, **LOCAL EXEC** (in single player that's the server):

```sqf
BT5_hide = false; [] execVM "test5_aa_lock.sqf";
```

You get a Titan AA, and an AI Cheetah spawns next to you. An OPFOR Neophron with a do-nothing crew circles at 3 km. Try to lock and fire. Damage to it is blocked, but every hit prints a `HIT` line. Then `BT5_stop = true;` and repeat with `BT5_hide = true;`. If you use ACE, repeat both with ACE loaded.

**Run it for both aircraft:** `BT5_heli = false` (a jet at 3 km, 400 m up) and `BT5_heli = true` (a helicopter 600 m out, 40 m up: the Apache's real threat is short-range AA and small arms).

Answers, for each aircraft: Titan locks / Cheetah fires / HIT lines appear, for hidden and not hidden.

### Test 6: Real network path through the extension (45 min, includes setup)

**Build the DLL (once):**

1. Install Rust from rustup.rs (default options; it will install the Visual Studio C++ build tools if needed).
2. In a terminal:
   ```
   cd phase0\extension
   cargo build --release
   ```
3. Copy `target\release\bridge.dll` and rename it to **`bridge_x64.dll`**.

**Make it a local mod:**

```
Arma 3\@bridge\bridge_x64.dll
```

(Put `@bridge` in your Arma 3 install folder.) In the Arma 3 Launcher: **Mods → ... → Add watched folder / Local mod** → pick `@bridge` and enable it. In **Parameters**, set **BattlEye off**. BattlEye blocks unsigned extensions, so this is required.

**Run:**

1. Load the test mission. In the debug console: `copyToClipboard str getPosASL player` and note the first two numbers (x, y).
2. LOCAL EXEC: `[] execVM "test6_extension.sqf";`. The chat should show a version number and "listening on udp 49500". If it says the extension isn't loaded, check the `.rpt` log in `%LOCALAPPDATA%\Arma 3\`.
3. In a terminal (Python 3 from python.org):
   ```
   python phase0\tools\fake_dcs.py --cx <x> --cy <y>
   ```
   Windows Firewall may ask about Arma: allow it on private networks.
4. Watch the jet and the hint. Then try `--jitter-ms 40 --drop 0.05` for a rougher network.

Answers: packets/s (want about 30), age_ms (want under 10 on the same PC), bad count (want 0), and smoothness compared with Test 4.

### Test 7: Does the jet show on the in-game tablet? (15 min)

Mods: CBA_A3 + **cTab 1erGTD** (Steam Workshop), plus ACE if you use it. Optionally add **Better CAS Environment (BCE)** for its ATAK view. Play as BLUFOR with a cTab Android or tablet in your inventory.

Debug console, **LOCAL EXEC**:

```sqf
BT7_hide = false; [] execVM "test7_ctab_bft.sqf";
```

Open the tablet (self-interaction menu or your CBA keybind). A BLUFOR A-164 with callsign **HAWG 11** circles you. Check that it appears, that the callsign is right, and how often the icon updates. Then `BT7_stop = true;` and repeat with `BT7_hide = true;`. If BCE is loaded, check its ATAK view too, and note your FPS with the tablet open.

**Run it for both aircraft** (`BT7_heli = false`, then `true`).

Answers, for each aircraft: whether the bridge's stand-in appears on the tablet by itself, or whether the bridge needs to draw its own marker.

---

## Results (fill in and paste back to Claude)

One column per aircraft. Blank = not done yet. Write what you saw, not just yes/no.

| Test | Question | A-10C II | AH-64D |
|---|---|---|---|
| 1 | `'server'` state reaches mission env? | | |
| 1 | `'mission'` + `a_do_script` works? | | |
| 1 | Outbox read-back = `msg1\|msg2\|msg3`? | | |
| 1 | LuaSocket loads in hooks? | | |
| 2 / 9 | Every weapon got an IMPACT line? lastAGL values? | | |
| 2 / 9 | Exact weapon names (paste the SHOT lines) | | |
| 2 / 9 | Gun START/STOP events? Gun name? | | |
| 3 / 10 | LOS proxy: sensor sees spot / weapon hits? | | |
| 3 / 10 | NO-LOS proxy: sensor sees spot / weapon hits? | | |
| 3 / 10 | Weapon follows a moved spot? | | |
| 3 | IR pointer visible on NVGs? Smoke OK? | | |
| 8 | Beam up: seen on NVGs at 2 / 5 / 10 nm? flash or flicker? seen without NVGs? | | |
| 8 | Ground dot: same, and does it look like a pointer spot? | | |
| 8 | Any `createInfraRed FAILED` in dcs.log? | | |
| 13 | Mirrored soldier / car: error avg and worst, re-spawns, looked continuous on the pod / TADS? | | |
| 13 | Any `unit type ... failed` in dcs.log? | | |
| 14 | Calibration log: which values moved for gun turret (Apache) and sight (TADS / pod), laser trigger | n/a (no turret) / pod: | |
| 4 | sim=false: avg/max error, smooth?, gear?, sound? | | |
| 4 | sim=true: avg/max error, smooth?, gear?, sound? | | |
| 5 | Not hidden: Titan lock / Cheetah fires / HIT lines | | |
| 5 | Hidden: Titan lock / Cheetah fires / HIT lines | | |
| 5 | Same with ACE (if used) | | |
| 6 | packets/s, age_ms, bad, smoothness (`fake_dcs.py` with / without `--heli`) | | |
| 7 | Not hidden: on cTab? callsign? update rate? | | |
| 7 | Hidden: on cTab? | | |
| 7 | BCE ATAK view (if loaded): shows? FPS with tablet open | | |

Also paste any error text from `dcs.log` or the Arma `.rpt` file.

# DCS ↔ Arma 3 Bridge: Phase 0

Eight small tests that answer the open questions in the design doc before any real bridge code depends on them. Each test is independent: do them in any order, one evening at a time. Fill in the results table at the bottom and paste it back to Claude.

```
phase0/
  dcs/Hooks/ArmaBridge_Test1_State.lua      Test 1  (DCS hook)
  dcs/Missions/ArmaBridge_Test2_Weapons.lua Test 2  (DCS mission script)
  dcs/Missions/ArmaBridge_Test3_Laser.lua   Test 3  (DCS mission script)
  dcs/Missions/ArmaBridge_Test8_Strobe.lua  Test 8  (DCS mission script; night; IR strobe)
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

1. Mission Editor, Caucasus. Player A-10C II with a mixed load: GBU-12, Mk-82, GBU-38, Mavericks, APKWS/Hydras, a CBU if you have one, and the gun.
2. A few ground targets on flat ground.
3. Triggers tab: new trigger, type **MISSION START**, no condition, action **DO SCRIPT FILE** → `ArmaBridge_Test2_Weapons.lua`.
4. Fly it. Drop or fire every weapon type at least once, then fire the gun.
5. Copy every `ARMABRIDGE T2` line from `dcs.log`.

Answers: whether each weapon is tracked to impact (`IMPACT` line with a small `lastAGL`), the exact DCS weapon names for the weapon map, and whether gun start/stop events fire.

### Test 3: Scripted laser guides a real GBU-12 (30 min)

1. Mission Editor, Caucasus. Player A-10C II with GBU-12s, bomb laser code left at **1688**.
2. Place and name these units exactly:
   - `TARGET`: a red vehicle on flat ground.
   - `JTAC_LOS`: blue infantry 2–5 km away with a clear view of TARGET.
   - `JTAC_NOLOS`: blue infantry behind a hill or ridge, no view of TARGET.
3. Trigger: MISSION START → DO SCRIPT FILE → `ArmaBridge_Test3_Laser.lua`.
4. In flight: **F10 → Bridge Test 3**.
   - **Lase (LOS proxy)**: TGP LSS on 1688. Spot found? Drop a GBU-12. Hit?
   - **Lase (NO-LOS proxy)**: same again.
   - **Shift spot 50 m N** while a bomb is falling: does the bomb follow?
   - **IR pointer on/off** at night with NVGs: visible?
   - **Green smoke**: visible on the target?

Answers: whether a scripted laser guides real LGBs, and whether the stand-in JTAC needs line of sight (it decides how the bridge places that unit).

---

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

To test your A-10C mod instead, set `BT4_class = "<classname>";` first (Eden: right-click the unit → Find in Config Viewer).

Answers: average/max error, whether it looks smooth, whether the gear moves (toggled every 10 s), whether there's engine sound, each for sim false and sim true.

### Test 5: Can AA lock a scripted jet? (20 min)

Test without ACE first. Debug console, **LOCAL EXEC** (in single player that's the server):

```sqf
BT5_hide = false; [] execVM "test5_aa_lock.sqf";
```

You get a Titan AA, and an AI Cheetah spawns next to you. An OPFOR Neophron with a do-nothing crew circles at 3 km. Try to lock and fire. Damage to it is blocked, but every hit prints a `HIT` line. Then `BT5_stop = true;` and repeat with `BT5_hide = true;`. If you use ACE, repeat both with ACE loaded.

Answers: Titan locks / Cheetah fires / HIT lines appear, for hidden and not hidden.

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

Answers: whether the bridge's stand-in jet appears on the tablet by itself, or whether the bridge needs to draw its own marker.

---

## Results (fill in and paste back to Claude)

| Test | Question | Result |
|---|---|---|
| 1 | `'server'` state reaches mission env? | |
| 1 | `'mission'` + `a_do_script` works? | |
| 1 | Outbox read-back = `msg1\|msg2\|msg3`? | |
| 1 | LuaSocket loads in hooks? | |
| 2 | Every weapon got an IMPACT line? lastAGL values? | |
| 2 | Exact weapon names (paste the SHOT lines) | |
| 2 | Gun START/STOP events? | |
| 3 | LOS proxy: TGP sees spot / GBU-12 hits? | |
| 3 | NO-LOS proxy: TGP sees spot / GBU-12 hits? | |
| 3 | Bomb follows a moved spot? | |
| 3 | IR pointer visible on NVGs? Smoke OK? | |
| 8 | Beam up: seen on NVGs at 2 / 5 / 10 nm? flash or flicker? seen without NVGs? | |
| 8 | Ground dot: same, and does it look like a pointer spot? | |
| 8 | Any `createInfraRed FAILED` in dcs.log? | |
| 4 | sim=false: avg/max error, smooth?, gear?, sound? | |
| 4 | sim=true: avg/max error, smooth?, gear?, sound? | |
| 5 | Not hidden: Titan lock / Cheetah fires / HIT lines | |
| 5 | Hidden: Titan lock / Cheetah fires / HIT lines | |
| 5 | Same with ACE (if used) | |
| 6 | packets/s, age_ms, bad, smoothness | |
| 7 | Not hidden: on cTab? callsign? update rate? | |
| 7 | Hidden: on cTab? | |
| 7 | BCE ATAK view (if loaded): shows? FPS with tablet open | |

Also paste any error text from `dcs.log` or the Arma `.rpt` file.

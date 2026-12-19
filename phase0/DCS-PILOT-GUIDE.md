# Phase 0: the DCS pilot's half

Thanks for helping. These four short tests show whether DCS can talk to Arma the way the bridge needs. You only need DCS. Nothing here changes your install for good, and every file comes out again at the end.

**You need:** DCS World with the **A-10C II** and the free **Caucasus** map, NVGs for the night test, and about **1.5 hours**. You can split it into two sessions.

**The files** come in `dcs-pilot-pack.zip`: four `.lua` files and this sheet.

**Folders:** everything goes under `%USERPROFILE%\Saved Games\DCS\` (`DCS.openbeta` if you run the beta). After each test, open `Logs\dcs.log`, search for `ARMABRIDGE`, and copy every line that matches.

---

## Test 1: Which script environment works (5 min)

1. Copy `ArmaBridge_Test1_State.lua` into `Scripts\Hooks\` (create the folder if it's missing).
2. Start any mission. Within about 5 s you should see one or two "hello" messages and a summary line.
3. Copy the `ARMABRIDGE` lines, then **delete the file from `Scripts\Hooks\`**.

## Test 2: Weapon tracking and names (20 min)

1. Mission Editor, Caucasus. Player A-10C II with a mixed load: GBU-12, Mk-82, GBU-38, Mavericks, APKWS or Hydras, a CBU if you have one, and the gun.
2. Add a few ground targets on flat ground.
3. Triggers: **MISSION START**, no condition, action **DO SCRIPT FILE** → `ArmaBridge_Test2_Weapons.lua`.
4. Fly it. Release every weapon type at least once, then fire the gun.
5. Copy the `ARMABRIDGE T2` lines.

## Test 3: Does a scripted laser guide a real GBU-12? (30 min)

1. Mission Editor, Caucasus. Player A-10C II with GBU-12s, bomb laser code **1688**.
2. Place and name these units exactly:
   - `TARGET`: a red vehicle on flat ground
   - `JTAC_LOS`: blue infantry 2–5 km away with a clear view of TARGET
   - `JTAC_NOLOS`: blue infantry behind a hill, with no view of TARGET
3. Trigger: MISSION START → DO SCRIPT FILE → `ArmaBridge_Test3_Laser.lua`.
4. In flight, open **F10 → Bridge Test 3** and try each item:
   - **Lase (LOS proxy):** TGP in LSS on 1688. Does it find the spot? Drop a GBU-12. Does it hit?
   - **Lase (NO-LOS proxy):** the same again.
   - **Shift spot 50 m N** while a bomb is falling. Does the bomb follow?
   - **IR pointer on/off** at night with NVGs. Can you see it?
   - **Green smoke.** Can you see it on the target?

## Test 8: The JTAC's IR strobe (30 min, night)

1. Mission Editor, Caucasus, **night**, low moon. Player A-10C II with NVGs.
2. Blue infantry on open flat ground about **9 km (5 nm)** from your start, named exactly `STROBE_JTAC`.
3. Trigger: MISSION START → DO SCRIPT FILE → `ArmaBridge_Test8_Strobe.lua`.
4. In flight, open **F10 → Bridge Test 8** and try each strobe style. **Range to JTAC** prints your distance.
   - **Flash, beam up 120 m** · **Flash, beam up 400 m** · **Flash, ground dot** · **Steady, beam up 120 m**

---

## Send back

The `ARMABRIDGE` lines from each test, any error text in `dcs.log`, and these answers:

| Test | Question | Your answer |
|---|---|---|
| 1 | Did you get "hello" messages? How many, and what did the summary line say? | |
| 2 | Did every weapon get an `IMPACT` line? Did the gun give START and STOP? | |
| 3 | LOS proxy: TGP found the spot? GBU-12 hit? | |
| 3 | NO-LOS proxy: TGP found the spot? GBU-12 hit? | |
| 3 | Did the bomb follow the moved spot? IR pointer visible on NVGs? Smoke visible? | |
| 8 | Each strobe style: seen at 2 / 5 / 10 nm? A clear flash or a flicker? Seen without NVGs? In the TGP? | |
| 8 | Did the ground dot look like a laser-pointer spot? (It mustn't be mistaken for a target mark.) | |

The same steps with more background are in `phase0/README.md`, Tests 1, 2, 3 and 8.

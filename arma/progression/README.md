# Bivouac progression

Ghost Recon Breakpoint–style progression for the solo JTAC missions. **You start with standard-issue kit (unlimited quantity). Each mission earns one thing.** Over a long campaign you work up to the best gear in your mods: IVAS and GPNVGs, .300 BLK suppressed MCXs, the finest optics and lasers. Saved to your own Arma profile. Written 15–16 Dec 2026; **not yet run in game**.

## How it works

**Tiers.** Every item from every loaded mod is sorted into a category and a tier (0–4) by real-world name, highest tier first:

| Category | Tier 0 (start) | Top tier |
|---|---|---|
| Rifles and MGs | M4A1, M16A4, M249, M240B, M320 | 4: MCX/.300 BLK, XM7, XM250, LVOA |
| Pistols | M9, M17, M18 | 2: Glock, Mk25, P226 |
| Launchers | M136 AT4, M72 | 3: Javelin, Stinger |
| Optics | M68 CCO, M150 RCO/ACOG | 4: thermal (PAS-13, clip-ons) |
| Muzzle | flash hiders, brakes | 4: SureFire RC2, Rugged, .300 BLK cans |
| Lasers and lights | PEQ-15, PEQ-2 | 4: NGAL, MAWL |
| Night vision | PVS-7 | 4: GPNVG-18, IVAS |
| Uniforms | OCP, ACU, MARPAT | 2: Crye G3/G4 |
| Body armor | IOTV, MTV, SPCS | 3: JPC, AVS, LV-MBAV |
| Helmets | IHPS, ACH, ECH, MICH | 3: Ops-Core FAST, Airframe |
| Radios (ACRE2) | PRC-343 | 3: PRC-117F |
| JTAC electronics | Rangefinder, laser designator | 2: UAV terminal, HuntIR |

The full rules are in `prog_catalog.sqf`. Middle steps include Mk18/HK416/SCAR at tier 3, PVS-14 → PVS-15 → PVS-31, EOTech → EXPS3/LPVO → Razor, and so on. **Items no rule names** (other armies' kit, oddball mod items) land in each category's middle tier. Magazines, grenades, medical supplies, maps, facewear, bipods and ordinary backpacks are always available.

**One reward per mission**, from the first open entry in the mission objective's table, then night, then the mission kind:

| Objective | Rewards, in order |
|---|---|
| Airbase | MQ-9 airframe, PVS-5, MQ-9 engine, flight suits, flight helmets, FLIR turret, NODs tier |
| Comms site | SATCOM datalink, radios tier, electronics tier |
| Air defense site | FLIR turret, launchers tier, optics tier |
| Compound / HQ | Ground control station, helmets, armor, uniforms tier |
| Depot | MQ-9 engine, rifles, muzzle, pistols tier |
| Convoy | MQ-9 engine, launchers, armor tier |
| CAS scenario | electronics, radios, optics tier |
| Kill house | lasers/lights, muzzle, rifles, pistols tier |
| Night (automatic) | NODs tier, lasers/lights tier |

That's 38 tiers + 5 MQ-9 parts + 3 aviator specials = **46 rewards** to max out.

**Parts build assets.** Collect all five MQ-9 parts and you get **Request ISR (MQ-9)**:
- one sortie per mission, 20 min on station, a 3 km orbit at 4,500 m over you
- it connects to your UAV terminal and shows on cTab's UAV feed
- no weapons, and enemy air defense can shoot it down
- it needs a UAV terminal (JTAC electronics, tier 2)
- it uses the RKSL MQ-9A if that mod is loaded, otherwise the base-game MQ-4A Greyhawk

**The standard to earn a reward:**
- **CAS scenario:** JTAC alive, no friendly or civilian killed, at least 75% of targets destroyed.
- **Kill house:** cleared, not killed, no civilian hit.
- `tools/score.py` grades what the game can't see: release without clearance, ABORT, danger close. If it fails you, run `call PROG_fnc_revokeLast;` in the debug console.

## Setup

1. Copy this `progression` folder into the mission folder.
2. In the mission's `init.sqf`:
   ```sqf
   PROG_objectives = ["airbase"];          // airbase, comms_site, air_defense, compound, depot, convoy; or []
   [] execVM "progression\prog_init.sqf";
   ```
   `cas`, `cqb` and `night` are added automatically.
3. Place any crate or object and name it `prog_bivouac`. It becomes your ACE arsenal, with a **Bivouac: progress** action that shows your tiers and parts.
4. Needs ACE3 and CBA_A3. Each player keeps their own progress.

## First run: check these

- The RPT log shows `[PROG]|INDEX|items=...;per_category=primary:N,...`. Every category should have a sensible count.
- Open the arsenal: you should see only standard issue (M4A1, M16A4, M249, M240B, IOTV, IHPS, PVS-7, M68, PEQ-15...) plus always-available items.
- `[PROG]|SPECIAL|id=avi_pvs5;classes=N`: N should be more than 0 with the PVS-5 mod loaded.
- The first run indexes every item (it can take several seconds with a big mod set). After that it's cached until you restart the game.
- To test quickly, raise a tier from the debug console: `private _s = call PROG_fnc_load; (_s get "levels") set ["nvg", 4]; [_s] call PROG_fnc_save; [prog_bivouac] call PROG_fnc_setupBox;`
- Reset everything: `profileNamespace setVariable ["CPL_PROG_v2", nil]; saveProfileNamespace;`

## Tuning

Everything lives in `prog_catalog.sqf`. `tools/test_progression.py` reads that file and checks the rules against real item names (`python3 -m unittest test_progression` in `tools/`). Add a test case whenever you move an item between tiers.

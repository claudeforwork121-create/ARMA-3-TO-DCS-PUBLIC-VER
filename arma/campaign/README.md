# Operation Long Haul (campaign core)

Design: `../../Campaign Design - Operation Long Haul.md`.

| File | What |
|---|---|
| `cba_settings.sqf` | Survivability (ACE medical): put it in the mission root |
| `camp_init.sqf` | Main and FOB, logistics runs, losing hauled kit on death, the mainline operations board, AI CAS / ISR gating, save to your profile |

## Setup (Eden)

1. Markers: `camp_main` (rear base, far from the fighting) and `camp_fob`. With Antistasi, its HQ marker `Synd_HQ` is used when `camp_fob` is missing (**VERIFY** the name in Ultimate). Optional: `camp_main_pad` for where deliveries spawn.
2. Objects: a crate named `camp_main_box` at Main and one named `camp_fob_box` at the FOB.
3. `init.sqf`:
   ```sqf
   [] execVM "progression\prog_init.sqf";
   [] execVM "ai_cas\ai_cas_init.sqf";
   [] execVM "ai_cas\ai_cas_isr.sqf";
   [] execVM "campaign\camp_init.sqf";
   ```
4. Copy `cba_settings.sqf` to the mission root.

## How it plays

- **Main arsenal:** everything your Bivouac tiers allow.
- **FOB arsenal:** standard issue plus only what was hauled in.
- **Haul to FOB: <category> crate** (action on the Main box) spawns a crate holding your earned items in that category. Drive it, sling it or carry it into the FOB (within 150 m, stopped) and the FOB arsenal gets those items.
- **Request a vehicle** spawns an unlocked vehicle at Main. Park it at the FOB to add it to the FOB pool. FOB vehicles come back at the FOB when you restart.
- **Lost on the way:** the same crate or vehicle can't be requested again for 45 min (`rebuild_min`).
- **Dying:** hauled items you were carrying leave the FOB stock and have to be hauled again.
- **Operations board** (action on either box): map held, ops done / ready / locked, current CAS weapons and ISR tier.
- **Completing an op:** from your mission's end trigger, Zeus or the debug console:
  ```sqf
  ["op2"] call camp_fnc_completeOp;        // checks the territory gate
  ["op2", true] call camp_fnc_completeOp;  // skips the gate (testing)
  ```
  Unlocks: vehicles, AI CAS weapons (op1 none, op3 gun, op8 + LGB, op12 + bombs), ISR tier (op1 Raven, op6 ScanEagle, op11 Shadow, op13 MQ-9), Bivouac tier jumps.
- **Territory held:** from Antistasi when it's running (**VERIFY** `markersX` / `sidesX` / `teamPlayer` in Ultimate). Otherwise set it by hand: `[25] call camp_fnc_setHeld;`.
- **Side missions:** pay one Bivouac reward through `PROG_fnc_missionEnd` as before.
- **Save:** `CPL_CAMP_v1` in the host's profile. Reset: `profileNamespace setVariable ["CPL_CAMP_v1", nil]; saveProfileNamespace;`

## Not done yet

- Antistasi's own arsenal and air support still need turning off in its parameters; the hook names are unverified.
- The mainline operations themselves (objectives, phases) aren't scripted. For now an op is "done" when you call `camp_fnc_completeOp`.
- Partisans, the forward supply point, supply helicopter runs and EW are flags with no behavior yet.
- Choosing Main's spot on Chernarus 2020 happens in game.

UNTESTED IN GAME. The first session is a test: check the `[CAMP]|…|INIT|` line in the RPT, then haul one crate and request one vehicle.

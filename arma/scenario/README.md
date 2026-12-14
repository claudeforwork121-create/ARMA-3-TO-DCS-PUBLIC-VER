# Self-running scenarios

No Zeus or game master: the generator builds the scenario and Arma runs it.

## One-time setup
1. Copy this `scenario` folder into your mission folder (the Gori terrain mission).
2. Put this in the mission's `initServer.sqf`:
   ```sqf
   SCN_data = call compile preprocessFileLineNumbers "scenario\scenario_data.sqf";
   [SCN_data] execVM "scenario\scenario_run.sqf";
   ```
3. Optional: also `[] execVM "ops_graphics_markers.sqf";` for the kill box and TRPs on the map.
4. Edit `scenario_classes.sqf` if you want RHS/CUP units instead of the vanilla defaults.
5. Requires CBA_A3 (already there with ACE3). Host the mission yourself (Singleplayer, or Multiplayer > Host).

## Every event
```
cd tools
python3 scenario_gen.py --list                                  # modes and ladder levels
python3 scenario_gen.py --mode cas_laser --difficulty 1          # random seed
python3 scenario_gen.py --mode mission --difficulty 3 --seed 4417
```
It prints a folder under `missions/out/`. Then:
1. Copy that folder's `scenario_data.sqf` over `scenario\scenario_data.sqf` in the mission.
2. You read `card_jtac.md`; your buddy reads `card_pilot.md` and sets the date, time and weather in the DCS mission editor to match.
3. **Don't open `answer_key.json`**: it has the hidden threats and the inject plan.
4. Play. When it ends (time limit, targets destroyed, you're killed, or `["manual"] call SCN_fnc_end` from the debug console), score it with `tools/score.py`.

## What Arma decides at run time
Python picks an area (a keypad, about 1.3 km square) for each target. Arma picks the exact spot: open ground, a treeline (`selectBestPlaces`), a road for convoys, or a building with enough positions for a garrison. Urban targets can move up to about 1.2 km if there's no suitable building in the keypad. The real positions go to the log, and the scoring tool uses those.

## Log format
Every event goes to the RPT file:
```
[SCN]|<seconds>|<EVENT>|key=value;key=value
```
Events: START, SPAWN, KILLED, JTAC (position every 10 s), JTAC_HIT, JTAC_KILLED, JTAC_UNCONSCIOUS, LASER_ON, LASER, LASER_OFF, INJECT, INJECT_FIRED, TIC_START, NOTICE, ERROR, END.

## Not yet tested in game
Written while your PC was away. Things to check on the first run:
- The class names in `scenario_classes.sqf` exist in your mod set.
- `B_IRStrobe` creates a visible IR strobe (ir_decoy inject).
- `ace_medical_fnc_addDamageToUnit` takes `[unit, damage, "LeftLeg", "bullet"]` in your ACE version (wounded inject).
- The `ace_unconscious` event fires for the JTAC.
- AD vehicles engage the bridge's shadow jet (Phase 0 Test 5).

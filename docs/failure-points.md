# Failure points: what can go wrong, what it leaves behind, what to do

Every place in the DCS-Arma bridge where something can fail, in the order data flows. Each row gives the **exact line** it leaves, so a failure is never a mystery. If something goes wrong:

1. Run `tools\bridge_bundle.ps1` on **both** PCs. It runs the setup check and packs every log below into one zip on the Desktop. Send both zips.
2. Or look it up here yourself: find the symptom, then check the line in the "Shows as" column.

3. Before blaming the game, rule out the code: `python3 -m unittest dev/stack/test_stack.py` runs DCS's scripts, the DLL, Arma's scripts and the voice service against each other offline, and `sh dev/audit/run_all.sh` checks every field on every seam. If both pass, the problem is in what only the game can do (engine commands, DCS's real API, ports, firewall, timing).

**Where the lines are**

| Short name | File | Written by |
|---|---|---|
| RPT | `%LOCALAPPDATA%\Arma 3\*.rpt`, lines starting `[BRG]\|time\|EVENT\|key=value;...` | Arma bridge (server) |
| Arma chat | in game, and the same text in the RPT | Arma bridge |
| EXP | `Saved Games\DCS\Logs\ArmaBridgeExport.log` | DCS export script (each seat's PC) |
| CAL | `Saved Games\DCS\Logs\ArmaBridgeTurret.log` | DCS export script, calibration mode |
| DCS log | `Saved Games\DCS\Logs\dcs.log`, lines with `[ArmaBridge]` | DCS mission script, hook |
| DCS screen | on screen in DCS | DCS mission script |
| STATS | RPT `STATS` every 30 s: `dll=[received,bad,stale,forwarded,sent,send_errors,fallback_weapons,held,unheard]` | DLL |

Aircraft: **both** unless the row says A-10C or AH-64D.

---

## 1. Install and setup (each PC)

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| Nothing happens at all in Arma | Arma chat `DCS bridge NOT running: bridge_x64.dll didn't load`; RPT `bridge extension not loaded` | BattlEye on, or `@bridge` not in the mod list | Start Arma with BattlEye off and `@bridge` loaded. `bridge_doctor.ps1` checks the DLL is there |
| Same, DLL loaded | Arma chat `DCS bridge DLL couldn't start: error: ...`; RPT `INIT result=error...` and `SETUP` | `transform.json` / `weapon_map.json` missing or broken, or port 49500 already in use | Re-run the installer; `bridge_doctor.ps1` shows who holds the port |
| Arma runs, no DCS data after a minute | Arma chat `Nothing from DCS after 60 s. Check: ...`; RPT `SETUP` | DCS not in a mission; export line missing from `Export.lua`; `HOST` wrong; firewall; VPN off | `bridge_doctor.ps1` on the DCS PC (checks the line, HOST, firewall, VPN) |
| Aircraft moves in Arma, no weapons, map or units | Arma chat `...not the mission script...`; RPT `SETUP` | `bridge_ms.lua` not added to the DCS mission | Mission Editor: MISSION START → DO SCRIPT FILE → `bridge_ms.lua` |
| Weapons arrive, aircraft doesn't move | Arma chat `...no aircraft data...`; RPT `SETUP` | `ArmaBridgeExport.lua` not installed or not in `Export.lua` | Install it; `bridge_doctor.ps1` |
| Export script never ran | no `EXP` file at all | not installed, or `Export.lua` line missing or misspelled | `bridge_doctor.ps1` |
| Export script can't send | EXP `started: ... LuaSocket MISSING` | DCS install's LuaSocket not found | Repair DCS; check `<DCS>\LuaSocket` exists |
| Export sends into the void | EXP `send to x:y failed (reason)` | wrong `HOST`, network or VPN down | Fix `HOST` in `ArmaBridgeExport.lua` (Arma PC's VPN address over the internet) |
| Mission script says hook, no relay | DCS screen `messages are piling up - the hook relay ... isn't running`; DCS log `nothing is collecting messages` | mission environment has no LuaSocket and `Scripts\Hooks\ArmaBridge.lua` isn't installed | Install the hook file, or desanitize LuaSocket in `MissionScripting.lua` (Phase 0 Test 1 decides) |
| Mission script can't reach Arma | DCS log `send to Arma failed (reason)` | `B.cfg.host` wrong, network or VPN down | Set it to the Arma PC's address |
| Arma never hears back from DCS (laser, units, hits) | RPT `DLL_SEND_ERR`; STATS `send_errors` rising; DCS screen `ARMA LINK LOST` | `dcs_host` wrong in `bridge_cfg`; firewall on the DCS PC (UDP 49501 in) | Fix `dcs_host`; `bridge_doctor.ps1 -Fix` on the DCS PC |
| One DCS feature stops (weapons in flight, strobe, map, buildings or link warnings) | DCS screen `Arma bridge: the <name> loop hit an error (see dcs.log); it keeps running`; DCS log `loop <name> failed (N so far, still running): ...` | a bug or an API change in that loop (it now keeps running instead of dying) | Send dcs.log (the bundle has it) |
| An Arma command is ignored | DCS log `command <t> refused: no lat` (or `... is not a number`) | the DLL and `bridge_ms.lua` from different versions, or a hand-made message | Same commit on both PCs |
| Hook relay can't receive | DCS log `hook can't listen on 49501 (...)` | the mission script bound the port first (direct mode, fine) or another program holds it | Fine in direct mode; otherwise close the other program |
| Export errors | `EXP` `error in the export (N so far, still running): ...` | a bug in the export script or a DCS change; other export scripts (SRS, Tacview) are unaffected | Send the EXP file |
| Arma DLL fault | RPT `SEND_FAIL` / `SETUP` with `error: internal fault in <command> (...)` | a bug inside the DLL, caught instead of crashing Arma | Send the RPT |
| Arma's commands arrive garbled | DCS log `message from Arma not understood` | DLL and `bridge_ms.lua` from different versions | Install both from the same commit (the bundle lists file hashes) |
| DCS data arrives garbled | RPT `DLL_BAD`; STATS `bad` rising | DCS scripts and DLL from different versions, or another program sending to 49500 | Same commit on both PCs |
| Two houses, nothing at all | both sides silent | VPN not connected on one PC | `bridge_doctor.ps1` prints each PC's Tailscale address; see `docs/setup/two-houses.md` |
| Some DCS data never shows (buildings, units' lead points, Apache turret and sight) | Arma chat `bridge_x64.dll is version X but these scripts need Y`; RPT `SETUP problem=bridge_x64.dll is version...`; self-test WARN `bridge extension` | the DLL is older than the scripts (for example the public repo's release with the private scripts) | Install `bridge-dll-windows` built from the same repo; the installer checks `BUILD.txt` and picks a matching zip from Downloads |
| Installer installs an old DLL | installer TODO `The bridge DLL from github.com/... is version X, but these scripts need Y` | the release it downloads is from another repo or older | Put the matching `bridge-dll-windows.zip` (Actions run of this repo) in Downloads and run it again |
| Aircraft jumps or freezes for a moment after a loading screen or a long stall | RPT `DLL_UNHEARD new=N`; STATS `unheard` rising | Arma wasn't reading for over 5 s, so the DLL dropped those DCS messages rather than replay them late (by design) | Nothing, unless it shows up during normal play: then the server is stalling; check its frame rate |
| A second mission in the same Arma session uses the first one's map | was: RPT `INIT result=already running` (old DLL) | the DLL kept the first mission's transform | Fixed: `init` now restarts the link; RPT shows `(restarted for this mission)` |
| Long DCS messages vanish | STATS `bad` rising, RPT `DLL_BAD` | a datagram the DLL couldn't receive whole (now counted, was silent) | Report it with the bundle |

## 2. Map and position

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| Everything is in the wrong place | Arma chat `DCS is on X but the bridge is calibrated for Y`; RPT `MAP ok=false` | different DCS map from the one in `transform.json` | Load the right map, or calibrate for this one (`docs/calibration.md`) |
| Slightly off everywhere | impacts a fixed distance from targets | transform not calibrated | `docs/calibration.md` |
| Aircraft in the ground or floating | first-night job 18 `height over Arma ground` | DCS and Arma ground heights differ; AGL is used, so mostly fine | Report the job 18 numbers |

## 3. The aircraft in Arma (stand-in and shadow)

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| Wrong aircraft shown (A-10 for the Apache, or the reverse) | RPT `HELLO airframe=... standin=... shadow=...` | class in `bridge_cfg airframes` not in this mod set (falls back) | First-night job 17 names the class used; fix the candidate names |
| No shadow at all: AA has nothing to shoot | RPT `SETUP shadow class ... can't be created` | shadow class missing | Same |
| Aircraft shakes | first-night job 18 `position jumps` / `attitude jumps` WARN; RPT `NET` large gaps | network jitter, or smoothing too low | Wired network; raise `smooth_tc` / `smooth_rot_tc` |
| Aircraft frozen in Arma | Arma chat `DCS link lost (or DCS paused)`; RPT `LINK_LOST` | DCS paused, or link down | Unpause; see section 1 network rows |
| Choppy link | Arma chat `DCS link is choppy (n late updates in 30 s)`; RPT `NET` | Wi-Fi, internet | `docs/setup/two-houses.md` |
| After a DCS mission restart, nothing for a while | RPT `DCS_RESTART` should appear within 5 s | (fixed) | If `DCS_RESTART` never appears after a restart, send the bundle |
| Swapped aircraft mid-session, odd behaviour | RPT `HELLO airframe=...` with the new type | expected: everything is rebuilt | If the old type stays in `SHADOW`, send the bundle |
| Two crew: one seat's data missing | STATS `held` rising (normal: the other seat is held back) | expected | Only one seat leads; its turret / sight angles come from either seat |

## 4. Weapons from DCS

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| A weapon lands as a 500 lb bomb | RPT `STATS unmapped=[...]`, `IMPACT fallback=true` | DCS weapon name not in `weapon_map.json` | Add it; first-night job 19 lists every mapping; `core/tests/aircraft_weapons.rs` |
| A mapped weapon becomes something else | RPT `AMMO_MISSING spec=... using=...` | none of the mapped Arma classes exist in this mod set | First-night job 19; fix the candidates |
| Keyword match picked an odd class | RPT `AMMO_KW kw=... found=...` | keyword found a different class than intended | Pin the right class name in `weapon_map.json` |
| Weapon goes off in the wrong spot | RPT `IMPACT x y dcs_x dcs_y on=...` (Arma impact vs DCS point) | building differs between maps (section 8), or transform | Compare `x,y` with `dcs_x,dcs_y`; `BLDG_DCS_ONLY` nearby explains it |
| Weapon never arrives | RPT `SHOT` without a matching `IMPACT` | DCS lost track (weapon left the map or the mission script stopped) | Send the bundle |
| Weapon not drawn in flight | first-night job 17 `main weapon drawn in flight` FAIL | the mapped Arma ammo has no model | Choose a class with a model in `weapon_map.json` |
| No launch, flight or gun sound | RPT `SOUND_MISSING ammo=...` | no sound file found in the game config for that ammo | Set `snd_launch` for that class in `bridge_cfg`; job 17 lists what was found |
| Sound arrives twice as late as it should | you hear it far too late | Arma already delays `playSound3D` by distance | `snd_delay false` |

## 5. Gun

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| A-10C gun rounds in the wrong place | RPT `IMPACT id=gun weapon=GAU8_burst x y` | rounds follow the nose; the transform or the pass angle | Compare with where you aimed |
| AH-64D gun fires, nothing lands | RPT `GUN_NO_AIM` | no turret angles: profile not calibrated, angles over 1 s old, or calibration stale / suspect | EXP says which: `turret NOT calibrated`, or `calibration stale/suspect`; RPT `CAL` |
| AH-64D rounds land long / short | RPT `GUN_PATH range tof` vs where you aimed | Arma's 30 mm drag differs from DCS's | Adjust `turret_muzzle_v` |
| AH-64D rounds go the wrong side | rounds mirror where you aimed | `az_sign` wrong | Set `az_sign = -1` in the Apache turret profile |
| AH-64D rounds wrong when banked | only in turns | bank direction | Report it with the `GUN_PATH` lines |
| Gun keeps firing in Arma | RPT `GUN_TIMEOUT` (switched off after 20 s) | DCS's stop event was missed | Harmless; send the bundle if it repeats |

## 6. Lasers

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| JTAC's laser not seen by the pod / TADS | DCS screen and log `JTAC laser code N is not valid in DCS; lasing on 1688` | code outside 1111-1788, or contains 0 / 9 | Use 1688 (bridge falls back and says so) |
| Same, code fine | Phase 0 Test 3 / 10 result | DCS needs line of sight from the stand-in JTAC | Phase 0 Test 3 decides |
| Aircraft's own laser spot not in Arma | RPT no `DCS_LASE` | sight not calibrated (EXP `sight NOT calibrated`), laser trigger not set (EXP `laser trigger NOT set`), calibration stale (RPT `CAL`) | Phase 0 Test 14 |
| A-10C: laser can never come across | EXP `sight NOT calibrated`, calibration log showed nothing moving | the pod's line of sight isn't readable from DCS | Known limit; the A-10 still works otherwise |
| Laser spot in the wrong place | RPT `DCS_LASE x y h` vs the target | TADS calibration angles wrong | Redo Phase 0 Test 14 |

## 7. Arma fire against the DCS aircraft

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| Arma shoots, DCS aircraft never hurt | no RPT `JET_HIT` | hidden shadow can't be hit | First-night job 17; if it fails, `shadow_visible true` |
| AI AA ignores the aircraft | no RPT `MISSILE` | AI won't engage a hidden aircraft | Same |
| `JET_HIT` in Arma, nothing in DCS | DCS log nothing; RPT `SEND_FAIL` or `DLL_SEND_ERR` | Arma → DCS link | Section 1 |
| Hits too weak / too strong in DCS | feel | `hit_bullet_k` / `hit_exp_k` | Tune in `bridge_ms.lua` |
| No missile warning in DCS | RPT `MISSILE` present, DCS screen nothing | Arma → DCS link | Section 1 |
| Flares don't fool Arma missiles | RPT `CM` present | Arma's missile ignores script-made flares, or the class is wrong | Job 17 flare check |

## 8. Ground units on the pod / TADS, and buildings

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| No troops on the pod | RPT `MIRROR units=0` | nothing within `unit_radius`, or civilians only, or `unit_mirror false` | Check the radius and sides |
| Troops in RPT, not in DCS | DCS log `unit type 'X' failed` | DCS type name wrong in `UNIT_TYPES` | Phase 0 Test 13 lists it; fix the name |
| Some troops missing in a big fight | RPT `UNIT_CAP cap=...`, DCS log `mirrored units at unit_max_dcs` | DCS struggling, cap lowered | Expected; squads still show their leader |
| Troops jump | Phase 0 Test 13 `respawns` | DCS AI blocked (a DCS building in the way) | Expected occasionally |
| Troops stutter | Phase 0 Test 13 numbers | DCS ground AI | Try `unit_retask_s 1.0`, `unit_lead_s 2.5` (both sides) |
| Pilot sees cover that isn't there for Arma | RPT `BLDG_DCS_ONLY` | DCS building where Arma has none (can't be removed) | Pick areas where that list is short |
| Arma buildings missing in DCS | DCS log `static type 'X' failed` | DCS static type name wrong | Check `static_types` names in the Mission Editor |

## 9. AH-64D calibration (and A-10C pod)

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| DCS updated, Apache gun / laser stop | Arma chat and DCS notice `... calibration is stale (DCS x)`; RPT `CAL state=stale` | DCS version differs from `calibrated_for` | Redo Phase 0 Test 14, update `calibrated_for` |
| Readings nonsense | EXP `out of the calibrated range`; RPT `CAL state=suspect` | numbers renumbered by an update, or wrong numbers | Same |
| Calibration never checked | hello `cal=unchecked` (RPT `HELLO`) | `calibrated_for` not set | Set it from the calibration log's first line |
| Wrong aircraft profile | EXP `no profile for X` | flying an aircraft the bridge has no profile for | Works for position and weapons; no gun turret or sight |

## 10. Performance

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| DCS frame rate drops | RPT `UNIT_CAP` falling | too many mirrored units | Automatic; lower `unit_max` / `unit_max_dcs` if needed |
| Arma frame rate drops | RPT `MIRROR` counts high, `BLDG_SENT` bursts | many units / buildings | Lower `unit_hz`, `bldg_per_scan` |

---

If a failure isn't in this list, that is itself a finding: send both bundles and say what you saw. Every new failure gets a row here and a line in the logs.

## AI pilot (voice service)

| Symptom | Shows as | Cause | Fix |
|---|---|---|---|
| Pilot window closes at start | `ERROR: can't listen for Arma on UDP 49511 ... Is another AI Pilot window open?` | a second AI Pilot (or drone) window already running | Close the other window |
| Push-to-talk does nothing | `ERROR: push-to-talk needs a package that isn't installed` or `ERROR in push-to-talk (...). Check the microphone; trying again in 5 s.` | voice packages missing, or no microphone | Run the installer; plug in / select the mic; `--text` works meanwhile |
| Pilot ignores some Arma events | `(message from Arma not understood, N so far: ...)` | DLL and voice service from different versions | Same commit for both |
| A call goes wrong but the session keeps going | `(pilot error, session continues)` with a traceback; `cas_log.txt` line with `error` | a bug in the pilot logic | Send `cas_log.txt` and the window text |

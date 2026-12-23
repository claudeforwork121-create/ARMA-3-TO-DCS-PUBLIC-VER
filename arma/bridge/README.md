# Bridge (Arma side)

`bridge_init.sqf` connects Arma to DCS through `bridge_x64.dll`. Design: `docs/design/bridge.md` §7.

**Server:** starts the extension, turns DCS weapon impacts and gun runs into Arma rounds, runs the optional shadow jet that Arma AA can lock, and sends the JTAC's laser, IR strobe, smoke and notices to DCS.
**Every client:** draws the smoothed proxy jet.

## Setup (Eden test mission)

1. Load `@bridge` (`bridge_x64.dll`) with BattlEye off.
2. Copy `bridge_init.sqf`, `bridge_strike.sqf`, `bridge_vis.sqf`, `config/transform.json` and `config/weapon_map.json` into `<mission>\bridge\`. (The `@long_haul` mod carries its own copies.)
3. In `init.sqf`: `[] execVM "bridge\bridge_init.sqf";`, before any scenario script.

Settings are the `bridge_cfg` hashmap at the top of the file: ports, proxy and shadow classes, gun rate and spread, laser rate, strobe classes. Set `bridge_cfg` before the script runs to override them.

The laser code sent to DCS is the JTAC's ACE code, or ACE's default (1111) if the JTAC never changed it.

## Where weapons hit

DCS sends each weapon's last point, its height and its velocity. `bridge_strike.sqf` follows that line through the Arma world and sets the weapon off at the first wall, window, roof, vehicle or ground it meets. Laser and IR spots carry their height to DCS, so a spot on an upper floor is up there in DCS too. First-night job 16 tests this in game without DCS.

## Apache gun (turret)

The AH-64D's 30 mm points where the gunner looks. Once `dcs/Scripts/ArmaBridgeExport.lua` is calibrated (steps in its header), every `jet` update carries the turret's angles. Arma flies each round along the real barrel, with gravity and the Arma ammo's drag, and sets it off where it meets the ground or the first wall on the way down. Settings: `turret_rate` (10.4 rounds/s, 625 a minute), `turret_spread_mil`, `turret_muzzle_v` (805 m/s), `turret_stale_s`, `turret_max_s`.

RPT lines: `GUN_PATH` (first round of each burst: turret az/el, range, flight time, impact) and `IMPACT ... weapon=M230_burst`. `GUN_NO_AIM` means the gun fired but no turret angles were arriving, so nothing was placed.

If the rounds land long or short of where the gunner aimed in DCS, adjust `turret_muzzle_v` first (the Arma ammo's drag is not DCS's). If they go to the wrong side when banked, see the bank note in `ArmaBridgeExport.lua`.

The 30 mm rounds themselves leave the muzzle (12 m out, clear of the rotor) and fly in Arma, so they crack past people near their path and stop at whatever they really meet. `GUN_PATH` is where Arma's terrain says the first round of a burst comes down.

## Weapons in the air, and their sound

Every Hellfire, rocket and bomb DCS tracks is drawn on every screen along DCS's own path (`bridge_vis.sqf`), using the mapped Arma ammo's model. While its motor burns (that ammo's `thrustTime`) it glows and leaves a smoke trail. Positions come 10 times a second, 50 near the ground, and are carried forward every frame in between. Smoke, illumination and training rockets aren't drawn.

Sounds are played on each machine and arrive late by distance / 343 m/s: the launch at the aircraft, the weapon's flight sound along its path (every `snd_fly_every` s), and the gun at the stand-in aircraft for every round DCS fires. Files come from the game config (the weapon that fires the mapped ammo, and the ammo's own flight sound), so RHS or ACE weapons bring their own. `snd_launch` (Arma ammo class to file) overrides any of them; `SOUND_MISSING` in the RPT names ammo with nothing found. Impacts are the real Arma ammo going off. `snd_delay false` turns the delay off.

## Arma fire against the DCS aircraft

The shadow Arma shoots at is the right kind of aircraft (`airframes`: a helicopter for the Apache, callsign ATTACK 11). Each hit is reported from the shooter's machine (HitPart) with where on the airframe it struck, and DCS sets off a small explosion at that spot on the real aircraft, sized by the round (`hit`) or the warhead (`indirectHit`). Blast damage with no hit report (a missile going off nearby) goes to the aircraft's centre. A guided missile launched at the shadow gives the DCS crew `MISSILE LAUNCH, n O'CLOCK`. Flares and chaff released in DCS come out of the shadow in Arma (`cm_flare`, `cm_chaff`), so Arma's heat-seekers can be fooled.

RPT lines: `JET_HIT` (what, where on the airframe), `MISSILE` (launch at the aircraft, clock, range), `CM`. The size of each DCS explosion is set in `dcs/bridge_ms.lua` (`hit_bullet_k`, `hit_exp_k`): tune on the first night.

Whether a hidden shadow can still be hit and attacked is checked by first-night job 17. If it can't, set `shadow_visible true`: the shadow becomes the aircraft players see, and no separate stand-in is drawn.

## The DCS aircraft's laser

With the Apache's TADS calibrated (`ArmaBridgeExport.lua` header, steps 5 and 6), Arma follows the TADS line of sight from the aircraft and puts a laser spot on `dcs_laser_code` (1688) at the first wall, vehicle or ground it meets: a `LaserTargetW` for Arma seekers and the AI pilot, and an ACE laser when ACE is loaded. RPT: `DCS_LASE`. Like a real laser it can't be seen by eye.

## The stand-in aircraft

Drawn on every screen from the newest update, smoothed. The age of an update is counted from DCS's own time stamp (the smallest delivery delay seen), so updates arriving unevenly don't make it jump. Its height is DCS's height above ground over Arma's ground at the predicted point, so a helicopter moving low follows Arma's ground. Attitude is eased toward each update (`smooth_rot_tc`, 0.06 s: about a third of the frame-to-frame steps for half a degree of lag, `tests/test_vis.py`). First-night job 18 measures it in game.

## Map and buildings

DCS reports its map every 30 s; if it isn't `dcs_map`, everyone gets a warning (positions would be wrong). `MAP` in the RPT.

The two games' maps don't have the same houses, and a low helicopter feels that most. Every `bldg_every` s the server sends Arma's buildings within `bldg_radius` of the aircraft to DCS, which places a stand-in building only where DCS has none of its own, so the pilot sees roughly the cover that exists in Arma (`BLDG_SENT`). DCS sends its own buildings near the aircraft back; any that Arma has nothing at are logged as `BLDG_DCS_ONLY` (and marked on the map with `bldg_markers true`): there the pilot sees cover, or a target, that isn't there for people in Arma. DCS's own houses can't be removed by script, so pick fight areas where that list is short.

## Ground troops on the pilot's pod

Every soldier and vehicle within `unit_radius` (5 km) of the aircraft, nearest `unit_max` (200) first, is mirrored in DCS one for one, friend and foe, players included: a rifleman, machine gunner, AT or MANPADS soldier, car, truck, APC, IFV or tank (`bridge_fnc_unitKind`; DCS types in `bridge_ms.lua` `UNIT_TYPES`). Twice a second the server sends each one that moved more than 0.5 m or turned more than 10 degrees (and every 3 s anyway), with where it will be in `unit_lead_s` (1.5 s). DCS walks or drives its copy toward that point at the speed that gets it there, so it moves continuously instead of jumping; only a unit more than 40 m off (80 m for vehicles: a DCS house in its way, say) is re-spawned in place. The copies hold fire, DCS's AI ignores them, and DCS weapons can't kill them: who dies is decided in Arma, and a killed Arma vehicle leaves burning-wreck smoke in DCS. DCS can't show stance (prone, crouched). `MIRROR` in the RPT every 30 s. Phase 0 Test 13 measures the smoothness in DCS; first-night job 20 checks the kinds in your mod set.

## When things go wrong

Every failure point, the line it leaves and what to do: `docs/failure-points.md`. Every test, for both aircraft: `docs/test-matrix.md`. After any problem: `tools\bridge_bundle.ps1` on both PCs and send the two zips.


- **DCS update after calibrating:** `ArmaBridgeExport.lua` reports the DCS version and whether the Apache calibration was made on it (`calibrated_for`), and flags readings that leave the calibrated range. If it's stale or suspect, Arma places no turret rounds and no laser spot, and both crews are told (`CAL`). `trust_stale_cal true` overrides.
- **Pause, lost link:** the aircraft is never carried forward more than `predict_max_s` (1 s), so it waits where it was last seen. After `link_lost_s` (3 s) without an update everyone is told (`LINK_LOST`, `LINK_BACK`) and the gun stops. A gun left "on" for `gun_max_s` (20 s) is switched off (`GUN_TIMEOUT`). DCS shows `ARMA LINK LOST` when Arma's 2-second heartbeat stops.
- **Mission restart in DCS:** seen from its mission clock going back (`DCS_RESTART`): every unit and building is sent again, weapons in flight are cleared. The extension no longer drops the restarted mission's messages as stale.
- **Airframe change:** stand-in and shadow are rebuilt, gun, turret and sight state cleared.
- **Big fights:** the nearest units (counted from the DCS laser spot when there is one) each get a DCS unit; past 75% of the cap, one per further squad (its leader), so no squad vanishes. DCS reports how late it runs every 5 s; above `unit_lag_hi` the cap drops toward `unit_min`, below `unit_lag_lo` it grows back (`UNIT_CAP`). DCS itself never holds more than `unit_max_dcs`.
- **Internet:** see `docs/setup/two-houses.md`. `NET` every 30 s: updates, largest gap, late updates; players are told if it's choppy.
- **Setup:** a minute after start, Arma names the missing piece in chat (`SETUP`). If the DLL didn't load, everyone is told at once. On either PC: `tools\bridge_doctor.ps1` (`-Fix` adds the firewall rule).

## First-night jobs for the bridge (private test pack)

`16_bridge_strike` (impacts on walls), `17_bridge_air` (shadow aircraft, sounds, weapon in flight: A-10C and AH-64D), `18_bridge_hover` (stand-in smoothness: Apache hover, A-10 pass), `19_bridge_weapons` (what every DCS weapon becomes in this mod set), `20_bridge_mirror` (what each kind of unit becomes in DCS).


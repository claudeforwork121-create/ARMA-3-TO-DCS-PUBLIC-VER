# Status

Last updated 2026-12-19. **Nothing has run inside Arma 3 or DCS yet.** Everything below is tested as far as it can be without the games. The rest waits for the first night (`first-boot.md`).

## Components

| Component | State | Where |
|---|---|---|
| Coordinate transform (Python + Rust) | Tested | `tools/bridge_transform.py`, `core/` |
| Calibration tool | Tested, including degenerate landmark sets | `tools/calibrate.py`, [calibration.md](calibration.md) |
| Bridge messages and weapon map | Tested (unit tests and 200k fuzzed messages) | `core/` |
| Arma extension, UDP both ways | Tested on Linux; Windows DLL built by CI | `extension/` |
| DCS scripts (Export, hook, mission) | Tested against a stubbed DCS API on Lua 5.1 | `dcs/` |
| Arma bridge, scenarios, kill house, progression, campaign (SQF) | Linted with HEMTT (no errors), not run in game | `arma/` |
| `@long_haul` mod (starts inside Antistasi Ultimate) | Built by CI | `mod/` |
| AI CAS pilot and ISR drone, voice side | Tested (parser, pilot brain, ISR, stress, radio sound); live audio not run | `voice/` |
| Debrief tools (scenario, CAS, kill house) | Tested, including damaged log lines | `tools/` |
| Self-test | Written; mod names checked against source | `arma/selftest/` |
| One-click installer and Steam presets | Written | `install/`, `docs/Arma Preset - *.html` |
| Terrain | PMC Georgia Tskhinvali downloaded (all packs complete, checked 2026-12-19); not yet unpacked or calibrated, waits for the PC | [setup/georgia-terrain.md](setup/georgia-terrain.md) |
| Phase 0 tests | Written, waiting on the PC (and a DCS pilot for Tests 1, 2, 3, 8) | `phase0/` |
| Apache gun turret (DCS angles to Arma barrel line) | Rust, Lua and SQF-VM tested; turret model values not yet found | `dcs/Scripts/ArmaBridgeExport.lua`, `arma/bridge/` |
| DCS weapons drawn and heard in flight; Arma hits placed on the DCS airframe; missile warning; flares; Apache laser spot in Arma | Rust, Lua and SQF-VM tested (helpers); in-game parts listed below | `arma/bridge/bridge_vis.sqf`, `bridge_init.sqf`, `dcs/` |
| Two crew, map check, stand-in smoothing, building exchange | Rust, Lua and SQF-VM tested | `core/src/crew.rs`, `bridge_init.sqf`, `bridge_ms.lua` |
| Both aircraft in every test (`docs/test-matrix.md`); every failure point catalogued (`docs/failure-points.md`); log bundle (`tools/bridge_bundle.ps1`); SQF-VM build pinned for CI (`dev/build_sqfvm.sh`) | Offline suites pass; SQF parse check over every bridge, first-night and Phase 0 script | `docs/`, `tools/`, `dev/` |
| Edge cases: stale calibration, pause / restart / airframe change, big fights, link loss, setup checks (`tools/bridge_doctor.ps1`) | Rust, Lua, SQF parse; doctor run against a fake DCS folder | `core/`, `dcs/`, `arma/bridge/`, `tools/` |
| Arma ground units mirrored on the DCS pod, steered smoothly | Rust, Lua (and a simulated DCS run: within 1 m) and SQF-VM tested | `bridge_init.sqf`, `bridge_vis.sqf`, `bridge_ms.lua` |

## Open questions settled from source (2026-12-19)

These were marked VERIFY. Each was checked against the mod's own source or the Arma wiki, so the game no longer has to answer them.

| Question | Answer | Source |
|---|---|---|
| ACE's default laser code | **1111**, until a player changes it. The bridge and AI CAS now read `ACE_DEFAULT_LASER_CODE` instead of assuming 1688 | ACE3 `addons/laser/XEH_preInit.sqf` |
| Class of the ACE IR strobe once attached | `ACE_IR_Strobe_Effect`, attached to the unit | ACE3 `addons/attach` |
| ACE medical setting names and values in `cba_settings.sqf` | All 12 exist with the values the comments describe. `advancedBandages` changed from 1 to 2: wounds only reopen in mode 2, so the reopen chance did nothing | ACE3 `initSettings.inc.sqf` (medical, medical_damage, medical_statemachine, medical_status, medical_treatment) |
| Mod names the self-test looks for | `cba_main`, `ace_main`, `ace_laser`, `acre_main`, `lambs_danger`, `kat_main`, `A3A_core` all correct | each mod's `script_component.hpp` |
| `BIS_fnc_gridToPos` result | `[[gridX, gridY], [width, height]]`. The AI pilot uses the square's centre | Arma wiki |
| `setPiPEffect` modes for the pod view | 0 normal, 2 thermal, 7 inverted thermal | Arma wiki |
| Does Antistasi Ultimate block remote calls to Long Haul functions? | No: its `CfgRemoteExec` allows all | Antistasi Ultimate `MissionDescription/CfgRemoteExec.hpp` |

## Still needs the game

| Question | Settled by |
|---|---|
| A typed grid lands on the right square of PMC Georgia | First-night test pack job 04; AI CAS first run |
| RHS bomb, rocket and gun class names (`rhs_ammo_gbu12`, `rhs_ammo_mk82`, `rhs_ammo_PGU13B_HE`); the GBU-31, Mk-84 and CBU keyword matches | Self-test; test pack job 06 |
| The stand-in jet's gear animation name, and whether animations play with simulation off | Phase 0 Test 4; test pack job 07 |
| Can Arma AA lock the hidden shadow jet? | Phase 0 Test 5 |
| Does the DCS jet show on cTab and BCE? | Phase 0 Test 7 |
| Which DCS Lua state reaches the mission (hook or direct transport) | Phase 0 Test 1 (DCS pilot) |
| Does a scripted DCS laser guide a real GBU-12, and does the stand-in JTAC need line of sight? | Phase 0 Test 3 (DCS pilot) |
| Is the scripted IR strobe visible on NVGs? | Phase 0 Test 8 (DCS pilot) |
| Do RHS bombs dropped by AI follow an ACE laser spot? | AI CAS Phase 0 tests 9–14 (`design/ai-cas-pilot.md` §11) |
| White-hot vs black-hot look in the pod (modes 2 and 7) | AI CAS first run, pod view |
| Can Piper's voice go into ACRE2? | Voice first run |
| What BCE already does for AI aircraft | First session with BCE loaded |
| Which drone models the modset has (RKSL MQ-9 for the top tier) | Self-test |
| Do the RHS templates load cleanly in Antistasi with CUP loaded? | First campaign session |
| Does PMC Georgia's terrain match DCS's river, highway, rail and town edge? | Fly the box in DCS, then calibrate ([calibration.md](calibration.md)) |
| Which AH-64D model values are the gun turret, and the bank direction | Turret calibration log (header of `ArmaBridgeExport.lua`) |
| Do Apache 30 mm rounds land in Arma where the gunner aimed in DCS? | Fire at a target visible in both games; compare `GUN_PATH` |
| Is a hidden shadow helicopter still hit by bullets and attacked by AI AA? RHS Apache class name; sound files found; missile drawn in flight | First-night job 17 |
| Size of DCS explosions for Arma hits (`hit_bullet_k`, `hit_exp_k`); do Arma flares fool Arma's AA missiles? | Fly over Arma AA with the bridge running |
| AH-64D gun turret, TADS and laser-trigger model values; whether the A-10C pod can be read at all | Phase 0 Test 14 (calibration log, both aircraft) |
| Does Arma already delay `playSound3D` by distance? (If so, set `snd_delay false`) | Listen to a launch from 1 km |
| Stand-in helicopter smooth in a low hover | First-night job 18 |
| What every DCS weapon becomes in this mod set | First-night job 19 |
| DCS static building type names (`static_types`), and how many DCS buildings Arma lacks in the fight area | Mission Editor; `BLDG_DCS_ONLY` lines on a flight |
| Two crew: does each seat's copy of Export.lua see the turret, TADS and laser trigger values? | Calibration log from both seats |
| Do mirrored units move smoothly in real DCS, and are the `UNIT_TYPES` names right? | Phase 0 Test 13 |
| What each Arma unit kind becomes in DCS | First-night job 20 |

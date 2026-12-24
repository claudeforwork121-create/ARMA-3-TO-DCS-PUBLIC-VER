# Status

Last updated 2026-12-23. **Nothing has run inside Arma 3 or DCS yet.** Everything below is tested as far as it can be without the games. The rest waits for the first night (`first-boot.md`).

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
| **Copying the rival setup (23 Dec 2026):** | | [design/radio-srs.md](design/radio-srs.md), [design/matching-map.md](design/matching-map.md) |
| SRS radio protocol client (radio step R1) and a probe tool | Rust tested: the protocol's own hex example, noise, and a fake server where two clients hear each other on 40.400 FM. Not yet run against a real SRS server | `core/src/srs.rs`, `core/examples/srs_probe.rs` |
| AI pilot on the SRS net (radio step R2): `--srs` talks on a frequency and sends what it hears to Whisper | Python tested on a fake SRS server (paced 40 ms Opus frames, whole transmissions out), and against the Rust client; not yet on a real SRS server | `voice/srs.py`, `voice/opus.py`, `voice/service.py` |
| Players' radio app v1 (radio step R3): one radio, push-to-talk, mixes everyone on the frequency | Python tested on a fake SRS server (frames, padding, mixing, jitter buffer, other nets ignored); sound card and keyboard not run here | `voice/radio_app.py` |
| TAK feed (Cursor-on-Target): the DCS aircraft, other player aircraft, and the JTAC's laser, IR, strobe and smoke | Rust tested over UDP and TCP; off unless `tak.json` exists. Not yet seen on a real ATAK/WinTAK | `core/src/cot.rs`, `extension/`, `config/tak.example.json` |
| Matching map: DCS terrain dump (heights, surface, control points, scenery) and scenery → Terrain Builder | Lua tested against a fake DCS; Python tested; control points load in `calibrate.py` | `dcs/Scripts/Hooks/ArmaBridgeTerrainDump.lua`, `dcs/terrain_dump_ms.lua`, `tools/scenery_to_tb.py` |
| **Matching map, automatic route:** GameRealisticMap config, build, and DCS-to-real-world alignment from road overlap (`auto_map.py` and `make_map.ps1` in tools) | Python tested (corner round-trip, a synthetic 12 m shift found within 2 m); GameRealisticMap itself not yet run (needs Windows and Arma 3) | `tools/` |
| Ride-along helicopters (H1): boardable shadow, locked pilot seat, doors shut in the air, landing on Arma ground, AI lands it if DCS goes quiet, lost in Arma when lost in DCS | SQF-VM tested (states), full stack test passes | `bridge_init.sqf` |
| Laser safety-zone warning (JP 3-09.3: 10 deg either side of the target-to-designator line) to the DCS pilot and the designator | SQF-VM tested (zone maths) | `bridge_init.sqf` |
| Server telemetry: the DCS server's mission script sends the pilot's aircraft (no Export.lua for the pilot) and every other blue player aircraft | Lua and Rust tested; off by default (`server_telemetry`), other aircraft on. Other aircraft drawn on every Arma screen (23 Dec): SQF-VM tested (prediction, helicopter detection), stack test passes | `bridge_ms.lua`, `core/src/messages.rs`, `bridge_init.sqf` |
| ROVER feed: the DCS pod or TADS picture, live, in **cTab** (helmet-cam page "<pilot> TGP"/"TADS": Arma's view where the DCS sight looks, with the real DCS picture over it) and in any browser ([design/rover.md](design/rover.md)) | Python, Rust and SQF-VM tested (capture with a demo picture, frames through the DLL, pieces put together, cTab camera aim); cTab, the browser control and the DCS viewport export not yet run | `rover/`, `extension/src/rover.rs`, `bridge_rover.sqf`, `dcs/MonitorSetup/` |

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
| Can Piper's voice go into ACRE2? (only until the voice service joins SRS, `design/radio-srs.md` step R2) | Voice first run |
| Does `srs_probe` join a real SRS server and hear the DCS pilot? | `cargo run --example srs_probe -- <server> PROBE 40.4 FM` with SRS running |
| Do the DCS aircraft and the JTAC's marks show on ATAK/WinTAK? | `tak.json` with `udp:239.2.3.1:6969`, a phone or PC with ATAK/WinTAK on the same network |
| ROVER: the feed on cTab's helmet-cam page, the camera off the stand-in, the browser control on top of cTab's video; does it show the frames smoothly (`ExecJS` at 4 a second); do exported viewports still draw in VR; AH-64D MPD viewport names | `rover_feed.py --demo` first, then the A-10C pod on the right MFCD ([design/rover.md](design/rover.md)) |
| Does the terrain dump run in DCS, and do roads and scenery come out right? | A 2 km box with `step = 20` first (`design/matching-map.md`) |
| Server telemetry: bank sign matches Export.lua; nose gear is draw argument 0 | Fly with both running once and compare the `[BRG]` jet lines |
| Other DCS aircraft: the stand-ins look right in the air and disappear 10 s after they leave | Fly a second player aircraft with `server_telemetry` on |
| Ride-along: doors lock in the air (`lockCargo`), the GetOut catch, the AI lands it (`land "LAND"`), RHS MELB class names | Phase 0 Test 15 (`design/radio-srs.md` H0); then as a client on a dedicated server for jitter |
| Do the DCS pilot and an Arma player talk over SRS with the stock SRS client in EAM mode? | `design/radio-srs.md` step R0, first night with the pilot |
| Does a passenger stay seated and see no jitter in a server-moved helicopter at 0–80 kt? | Phase 0 Test 15 (`design/radio-srs.md` H0) |
| DCS type names of the AH-6J/MH-6J mod; does the mod run on the current DCS version? | Mission Editor, before buying or installing anything for it |
| RHS MELB MH-6M / AH-6M class names | Self-test or config viewer |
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

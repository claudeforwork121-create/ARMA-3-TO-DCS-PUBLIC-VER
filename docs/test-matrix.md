# Test matrix: every test, for both aircraft

**Rule:** every test that checks something for one aircraft checks it for the other too: the A-10C II and the AH-64D. A pass on one says nothing about the other. Where a check truly can't apply (the A-10's gun has no turret), the row says so, and a test checks that the A-10 correctly sends **no** turret data.

When something fails: `docs/failure-points.md` (what each log line means) and `tools/bridge_bundle.ps1` on both PCs (everything in one zip).

## Offline (no game needed; run on any PC or in CI)

| Test | What it checks | A-10C | AH-64D | Run |
|---|---|---|---|---|
| `dcs/tests/test_lua.py` `test_export_jet_json` | position update, hello (version, calibration state, escaped names), NaN guard, chaining, the startup log | ✓ | ✓ | `cd dcs/tests && python -m unittest test_lua` |
| `test_export_unknown_aircraft` | an aircraft with no profile still flies, and the log says what it lacks | (F-16) | (F-16) | same |
| `test_export_turret` | gun turret angles from calibrated values; clamping | none sent (no turret) | ✓ | same |
| `test_export_calibration_log` | calibration log: DCS version line, changed model and cockpit values | ✓ | ✓ | same |
| `test_export_sight_and_countermeasures` | sight angles and laser (pod / TADS), flares and chaff, rearm ignored | ✓ | ✓ | same |
| `test_export_calibration_state` | unchecked / ok / stale (DCS updated) / suspect (out of range) | ✓ | ✓ | same |
| `test_export_send_errors_logged` | a failing send is logged with its reason | ✓ | (shared code) | same |
| `test_both_aircraft_whole_sortie` | shot, tracking, impact for each weapon type; gun on/off and its name; shot down | GBU-12, AGM-65, Hydra, GAU-8 | Hellfire, Hydra, M230 | same |
| `test_both_aircraft_hit_and_warned` | Arma hit placed on the airframe; missile warning | ✓ | ✓ | same |
| `test_helicopter_pilot`, `test_weapon_lifecycle`, `test_impact_height_and_direction` | helicopter pilots recognised; weapon tracking details | ✓ | ✓ | same |
| `test_hit_on_the_airframe`, `test_mirrored_units_move_smoothly`, `test_buildings_both_ways`, `test_link_watch_and_lag`, `test_mission_reports_map`, `test_silent_failures_are_logged`, laser, strobe, commands, decoder | aircraft-independent mission script parts | shared | shared | same |
| `core` `cargo test` | messages (jet with turret/sight, hello, mission, bldg, cm), restart detection, two crew, transform, weapon map | ✓ | ✓ | `cd core && cargo test` |
| `core/tests/aircraft_weapons.rs` | every weapon each aircraft carries maps to a real Arma weapon with the right mode | 15 weapons | 12 weapons | same |
| `crew.rs` `two_seats_one_lead` | two seats sending; one leads; the other's angles fill in; takeover | single seat (same path) | ✓ | same |
| `extension` `cargo test` | UDP both ways through the DLL code | shared | shared | `cd extension && cargo test` |
| `arma/bridge/tests/test_turret.py` | barrel direction, round flight, **centred turret = the A-10's nose line** | ✓ | ✓ | `dev/build_sqfvm.sh`, then `SQFVM=<path> python -m unittest test_turret test_vis test_strike` |
| `test_vis.py` | sound files, flight between updates (bombs fall, missiles fly), sound delay, clock, hit kinds, unit updates, timing fit, hover smoothing | ✓ | ✓ | same |
| `test_strike.py` | weapons hit the wall they were aimed at | ✓ | ✓ | same |
| `tools` Python tests | transform, scenario, scoring, replay | shared | shared | `cd tools && python -m unittest ...` (see CI) |
| `tools/bridge_doctor.ps1`, `bridge_bundle.ps1` | parse and help (CI); a run against a fake DCS folder | shared | shared | CI Windows job |

## In Arma, without DCS (first-night jobs, kept in the private repo)

| Job | What it checks | A-10C | AH-64D |
|---|---|---|---|
| `16_bridge_strike` | weapons stop on walls and roofs; each weapon class goes off | bombs, Maverick | Hellfire (same code) |
| `17_bridge_air` | stand-in class; hidden shadow hit by bullets and engaged by AI AA; flares; gun / launch / flight sounds found and played; main weapon drawn in flight | jet at 400 m, GAU-8, Maverick | helicopter at 60 m, M230, Hellfire |
| `18_bridge_hover` | stand-in smoothness through the real code, height over Arma ground | fast banking low pass | low hover, rocking |
| `19_bridge_weapons` | what every DCS weapon becomes in this mod set | all entries | all entries |
| `20_bridge_mirror` | what each kind of Arma unit becomes in DCS | shared | shared |

## In DCS (Phase 0, `phase0/`): run each in both aircraft

| Test | What it checks | A-10C | AH-64D |
|---|---|---|---|
| 1 | which Lua state reaches the mission | ✓ | ✓ |
| 2 / 9 | every weapon tracked to impact; exact DCS names; gun events | Test 2 load | Test 9 load (Hellfires, Hydras incl. smoke / illum / training, M230) |
| 3 / 10 | a scripted laser guides the aircraft's laser weapon; JTAC line of sight | GBU-12, TGP LSS | Hellfire, TADS LST |
| 8 | IR strobe seen on NVGs | ✓ | ✓ |
| 13 | mirrored Arma units move smoothly on the sensor | targeting pod | TADS |
| 14 | calibration: turret, sight, laser trigger values; DCS version | pod (may not be readable) | turret, TADS, laser |

## In Arma with the Phase 0 scripts (`phase0/arma/`): run each with `BTn_heli` false and true

| Test | What it checks | A-10C (`BTn_heli = false`) | AH-64D (`BTn_heli = true`) |
|---|---|---|---|
| 4 | local stand-in smooth with jittery updates | 2 km circle, 150 m/s, 500 m | 600 m circle, 35 m/s, 40 m |
| 5 | Arma AA locks and hits the shadow, hidden and not | jet 3 km out, 400 m | helicopter 600 m out, 40 m |
| 6 | real network path through the DLL (`fake_dcs.py`, with and without `--heli`) | ✓ | ✓ |
| 7 | stand-in on cTab / BCE | ✓ | ✓ |

## Live, both games

A sortie in each aircraft over the same target area, with the bridge running. Check, per aircraft: aircraft position in Arma; each weapon in flight and its impact; gun rounds; the aircraft's laser spot (`DCS_LASE`); troops on the sensor; Arma fire reaching the aircraft (`JET_HIT`, `MISSILE`); flares (`CM`); nothing in `SETUP`, `DLL_BAD`, `SEND_FAIL`, `LINK_LOST`. Then `tools/bridge_bundle.ps1` on both PCs, even if all went well: the numbers in it are the baseline for next time.

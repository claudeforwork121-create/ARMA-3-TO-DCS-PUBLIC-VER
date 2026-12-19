# Development

## Repository layout

```
arma/                 Arma 3 side (SQF)
  bridge/               the DCS bridge: impacts, gun, laser/IR/smoke out, shadow and proxy jets
  ai_cas/               AI CAS pilot and ISR drone
  campaign/             Operation Long Haul: Main/FOB, logistics, 15 operations, unlocks, ACE settings
  progression/          Bivouac gear tiers and MQ-9 parts, saved to the player's profile
  scenario/             self-running CAS scenarios
  killhouse/            randomised kill house
  selftest/             first-boot PASS / WARN / FAIL check
  ops_graphics_markers.sqf
core/                 Rust library: transform, messages, weapon map (any OS)
extension/            Rust: the Arma extension, bridge_x64.dll
dcs/                  DCS side (Lua): Export telemetry, hook relay, mission script, F10 ops graphics
voice/                AI pilot voice service: push-to-talk, Whisper, 9-line parser, pilot brain, Piper
tools/                Python 3.8+ tools, standard library only: calibration, generators, debriefs, replay
config/               transform, weapon map, ops graphics, calibration landmarks template
mod/                  @long_haul: packs arma/ as a mod that starts itself inside Antistasi Ultimate
install/              one-click Windows installer
phase0/               the eight Phase 0 tests, and the DCS pilot's guide
missions/out/         an example generated scenario (scenario_gen.py writes here)
docs/                 guides, designs, status, Steam presets
training/             CAS / JTAC / CQB training material (public part), kneeboard cards
```

Each folder with more than a couple of files has its own README.

## Tests

CI runs everything below on every push and pull request (the Actions tab).

**Python** (standard library; `lupa` for the Lua tests; `pyproj`, `numpy` and `scipy` add extra checks):

```
cd tools && python3 -m unittest test_transform test_scenario_gen test_score test_replay test_killhouse test_progression test_cas_score -v
cd voice && python3 -m unittest discover tests -v
cd dcs/tests && python3 -m unittest test_lua -v      # runs on Lua 5.1, DCS's version, when lupa has it
```

**Rust** (rustup.rs):

```
cd core && cargo test
cd extension && cargo test
```

**SQF:** HEMTT lints and builds `mod/` in CI. To lint locally, run `hemtt check` in `mod/`.

## Builds

| Output | Built by | Manually |
|---|---|---|
| `bridge_x64.dll` | CI, "Build Windows bridge_x64.dll" | `cd extension && cargo build --release`, then copy `target\release\bridge.dll` to `<Arma 3>\@bridge\bridge_x64.dll` |
| `@long_haul` | CI, "Build @long_haul mod (HEMTT)" | `cd mod && hemtt build` |
| Release `latest` | CI, on every push to `main` | — |

The installer downloads the `latest` release, so merging to `main` is what ships.

## Conventions

- **Paths in docs** are written from the repository root (`docs/first-boot.md`, `arma/bridge/`).
- **SQF:** functions are `<area>_fnc_<name>` (`bridge_`, `aicas_`, `camp_`, `PROG_`, `SCN_`, `KH_`). Each area logs tagged lines to the RPT (`[BRG]`, `[CAS]`, `[CAMP]`, `[SCN]`, `[KH]`, `[SELFTEST]`), which the debrief tools read. Remember that SQF variable names ignore case.
- **Messages** between the games are JSON over UDP. `core/src/messages.rs` is the reference for every field.
- **A fix comes with a test** that fails without it.

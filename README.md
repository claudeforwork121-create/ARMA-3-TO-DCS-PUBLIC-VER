# DCS ↔ Arma 3 Bridge

A DCS pilot flies CAS for Arma players: his jet, weapons and the JTAC's laser are shared between the two games. Full plan: `DCS-Arma Bridge Design.md`.

**Install:** import the two Steam presets in `docs\`, then double-click **`install\Install Long Haul.bat`** (`install/README.md`). **First night:** `FIRST BOOT.md`.

## Status

| Part | State |
|---|---|
| Design doc | Done (v0.1) |
| Phase 0 tests | Written, waiting on your PC: see `phase0/README.md` |
| Coordinate transform (Python + Rust) | **Done and tested** |
| Calibration tool | **Done and tested** |
| Ops graphics (kill box, CPs, IPs, TRPs) | **Done and tested**; TRPs need a terrain survey |
| Scenario generator (Python + Arma SQF) | **Python done and tested**; SQF linted, not run in game |
| Scoring tool | **Done and tested** |
| Phase 1 core (messages, weapon map) | **Done and tested** (Rust) |
| Phase 1 extension (UDP both ways) | **Done and tested** on Linux; build the Windows DLL on your PC |
| Phase 1 DCS scripts (Export, hook, mission) | **Tested against a stubbed DCS API**; not run in DCS |
| Phase 1 Arma bridge SQF | Linted, not run in game |
| Replay / synthetic attack tool | **Done and tested** |
| Randomized kill house (generator, scorer, adaptive difficulty) | **Python done and tested**; SQF linted, not run in game: see `arma/killhouse/README.md` |
| Terrain box (Gori, Caucasus) | Origin chosen (provisional). **Arma terrain: PMC Georgia Tskhinvali** (real-world data, should cover Gori; Sokhumi as fallback). See `docs/Georgia Terrain.md` |
| Bivouac progression (tiered gear unlocks, MQ-9 parts → ISR) | **Python tests pass**; SQF not run in game: see `arma/progression/README.md` |
| Weapon map | RHS USAF first, vanilla backups; GBU-31, Mk-84, CBU-87/97 still TBD (Mk-82 fallback) |
| Mod presets (Launcher) | Done: `docs/Arma Preset - Shared.html` (52) and `- Client Only.html` (3), ~116 GB, no DLC; see `docs/MODLIST.md` |
| ACRE2 and HOTAS guides | Done: `docs/ACRE2 Setup for the JTAC.md`, `docs/HOTAS Setup - TFlight HOTAS X.md` |
| AI CAS pilot + ISR drone (voice, Arma AI) | **Voice side done and tested** (parser, pilot brain, ISR operator, text mode). **Extension link done and tested** (UDP 49510/49511). **Arma side written** (`arma/ai_cas/`), linted, not run in game. Live audio not run |
| AI CAS debrief | **Done and tested** (`tools/cas_score.py`) |
| First-boot self-test | **Written** (`arma/selftest/`, `pc_setup.ps1 -SelfTest`); see `FIRST BOOT.md` |
| Long campaign (Operation Long Haul) | Written, not run in game: Main/FOB, logistics, all 15 operations, flag unlocks, CAS/ISR gating (`arma/campaign/`). Antistasi hooks checked against its source. Runs inside Antistasi via the **@long_haul** mod (`mod/`, built by CI) |
| Replay | Drewski Replay Mod chosen (campaign design section 7) |

## Training set

`training/` holds the public training volumes (5–10, 12) and kneeboard cards 9–16. Start with `training/README.md`.

## Danger-close distances

Real danger-close figures come from a distribution-limited publication, so they aren't in this repo. `tools/score.py` reads them from `config/red_distances.json` if that file exists (it's in `.gitignore`); without it every weapon uses a conservative 500 m placeholder. The file is a flat JSON map of weapon name to metres, using the names in `score.py`'s `WEAPONS` table, e.g. `{"GBU-12": 0, "30 mm gun": 0}` with your own numbers.

## Layout

```
DCS-Arma Bridge Design.md     the plan
config/
  transform.json              Gori box transform (identity until calibrated)
  weapon_map.json             DCS weapon -> Arma ammo (TBD entries use the fallback)
  ops_graphics.json           kill box, CPs, IPs, TRPs (generated)
  landmarks_template.csv      fill in for calibration
core/                         Rust: transform, messages, weapon map (any OS)
extension/                    Rust: Arma extension, Phase 1 (bridge_x64.dll)
dcs/
  bridge_ms.lua               mission script (weapons out, laser/IR/smoke/units/notices in)
  Scripts/ArmaBridgeExport.lua   own-jet telemetry, chains Export.lua
  Scripts/Hooks/ArmaBridge.lua   network relay if the mission can't use LuaSocket
  ArmaBridge_OpsGraphics.lua  F10 marks for the ops graphics
  tests/test_lua.py           runs the Lua against a fake DCS API
arma/
  bridge/bridge_init.sqf      Arma side: impacts, gun, laser/IR/smoke out, shadow jet, proxy jet, [BRG] log
  scenario/                   self-running scenarios (see its README)
  killhouse/                  randomized kill house: kh_run.sqf builds it, logs [KH] lines (see its README)
  progression/                Bivouac unlocks: gear tiers, MQ-9 parts, saved to your profile (see its README)
  ops_graphics_markers.sqf    kill box and TRPs on the Arma map
tools/                        Python 3.8+, standard library only
  bridge_transform.py, calibrate.py      transform and calibration
  ops_graphics.py             generates the ops graphics files
  scenario_gen.py             builds a scenario + mission cards + answer key
  score.py                    debrief from the Arma RPT
  killhouse_gen.py            builds a random kill house (difficulty 0-5, or auto from your history)
  killhouse_score.py          kill house score, floor-plan debrief, skill trend
  replay.py                   record / replay / synthetic CAS pass without DCS
  cas_score.py                AI CAS / ISR debrief from the RPT and the voice log
  test_*.py                   Python tests
docs/                         ops graphics, mod presets + MODLIST, ACRE2 and HOTAS guides
missions/out/                 generated scenarios (one folder each)
missions/killhouse/           generated kill houses (one folder each)
scores/history.csv            created by score.py
scores/killhouse_history.csv  created by killhouse_score.py
voice/                        AI CAS pilot: parser, pilot brain, ISR operator, voice service (see its README)
arma/ai_cas/                  AI CAS pilot and ISR drone, Arma side (see its README)
arma/selftest/                first-boot PASS / WARN / FAIL check
arma/campaign/                Operation Long Haul: core, 15 operations, flag unlocks, survivability settings (see its README)
mod/                          @long_haul: packs the scripts as a mod that starts itself inside Antistasi Ultimate (see its README)
phase0/                       the Phase 0 tests
```

## Running the tests (Mac or PC)

GitHub Actions runs all of these on every push (Actions tab). To run them yourself:

Python (no installs needed; installing `pyproj` adds an extra check; `lupa` is needed only for the Lua tests):

```
cd tools
python3 -m unittest test_transform test_scenario_gen test_score test_replay test_killhouse test_progression test_cas_score -v
cd ../dcs/tests
python3 -m unittest test_lua -v
cd ../../voice
python3 -m unittest discover tests -v
```

Rust (install from rustup.rs first):

```
cd core && cargo test
cd ../extension && cargo test
```

Build the Arma extension on Windows (once the PC is back):

```
cd extension
cargo build --release
copy target\release\bridge.dll  <Arma 3>\@bridge\bridge_x64.dll
```

Both should end with all tests passing.

## The terrain box

Provisional choice: 16 × 16 km centred on Gori (41.985° N, 44.115° E).

```
UTM zone 38N
SW corner  418600 E, 4640400 N
NE corner  434600 E, 4656400 N
```

Before you build anything in Arma, fly the box in DCS and check that the river, highway, rail line and Gori's town edge are where the real ones are. To move or resize the box:

```
python3 tools/calibrate.py origin --lat <centre lat> --lon <centre lon> --size 16000 --out config/transform.json
```

**Arma terrain:** use PMC Georgia Tskhinvali (`docs/Georgia Terrain.md`); calibration absorbs its own origin. The alternative is building one from SRTM and OpenStreetMap data cropped to exactly that SW/NE box, in UTM zone 38N, so that Arma x = easting − 418600 and Arma y = northing − 4640400. If the Arma terrain matches the real world perfectly, the transform stays at identity; calibration measures and corrects the difference between DCS's map and Arma's.

## Calibration (after the Arma terrain exists)

1. Copy `config/landmarks_template.csv` to `config/landmarks.csv`.
2. Pick 10–20 sharp points spread over the whole box: bridge ends, road junctions, rail crossings, field corners.
3. For each point:
   - **DCS:** lat/lon from the F10 map or mission editor (decimal or degrees-minutes-seconds both work), plus ground altitude if shown.
   - **Arma:** stand exactly on it, debug console `copyToClipboard str getPosASL player`. The first two numbers are x, y; the third is the ground height.
4. Run:
   ```
   python3 tools/calibrate.py fit --landmarks config/landmarks.csv --transform config/transform.json
   ```
5. Read the report:
   - **RMS under 5 m = PASS.**
   - Lines marked `<- check` are probably mis-identified landmarks. Re-measure them or set `use` to `n`.
   - **Leave-one-out** says how well the fit predicts a point it didn't see. If it's much worse than RMS, add landmarks.
   - **Ground height Arma−DCS** shows where the two games disagree on elevation (it affects line of sight).
6. Spot-check any point:
   ```
   python3 tools/calibrate.py convert --transform config/transform.json --ll 41.9852 44.1124
   python3 tools/calibrate.py convert --transform config/transform.json --arma 8000 8000
   ```

The Rust extension reads the same `transform.json`.

## When the PC is back: order of work

**Shortcut for steps 2–3:** GitHub builds the DLL for you on every push. On the repo's **Actions** tab, open the latest green **CI** run and download **bridge-dll-windows**. Then, in PowerShell from the repo folder:

```
powershell -ExecutionPolicy Bypass -File tools\pc_setup.ps1 -DllZip "$env:USERPROFILE\Downloads\bridge-dll-windows.zip" -Mission "<your Eden test mission folder>" -Replay
```

It checks Python and Arma, installs `@bridge\bridge_x64.dll`, copies the bridge files and the `init.sqf` line into the mission, runs the Python tests, sends a synthetic GBU-12 pass and saves the `[BRG]` log lines to `phase1_replay_result.txt`. Add `-Phase0` instead of `-Replay` to install the Phase 0 DLL and test scripts for Test 6. Nothing is deleted; anything it overwrites is kept as `.bak`. You still enable `@bridge` and turn BattlEye off in the Launcher yourself.


1. Phase 0 Tests 1 and 7 first, then the rest (`phase0/README.md`). Test 1 decides the DCS transport (direct vs hook).
2. Build the extension DLL, copy `config/*.json` into `<mission>\bridge\`.
3. Without DCS: `python3 tools/replay.py attack --tx <x> --ty <y> --send` with `bridge\bridge_init.sqf` running. A bomb should land at the point, and `[BRG]` lines appear in the RPT.
4. With DCS: install the three DCS scripts, place `JTAC_PROXY`, fly a pass on a target, lase it.
5. Fill `weapon_map.json` from the `unmapped` stat and the Volume 4 dump script.
6. Survey the TRPs, calibrate the transform, re-run `ops_graphics.py --transform config/transform.json`.
7. First generated scenario: `scenario_gen.py --mode cas_dry --difficulty 0`, then score it.
8. Kill house (needs no DCS, so it can come first): put a `kh_origin` marker on flat ground, run `killhouse_gen.py --difficulty 0`, and do the first-run checks in `arma/killhouse/README.md`.

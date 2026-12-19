# Tools (Python 3.8+, standard library only)

| Tool | |
|---|---|
| `calibrate.py` | Fit, check and use the DCS ↔ Arma transform ([docs/calibration.md](../docs/calibration.md)) |
| `bridge_transform.py` | The transform itself (shared with the tests) |
| `ops_graphics.py` | Generates the kill box, IPs and TRPs: config, F10 script, Arma markers, CSV and PNG |
| `scenario_gen.py` | Builds a CAS scenario, mission cards and an answer key in `missions/out/` |
| `score.py` | Scenario debrief from the Arma RPT |
| `cas_score.py` | AI CAS / ISR debrief from the RPT and the voice log |
| `killhouse_gen.py` / `killhouse_score.py` | Randomised kill house (difficulty 0–5, or adaptive) and its debrief |
| `replay.py` | Record, replay or fake DCS traffic; `attack` sends a synthetic bomb pass |
| `gen_fixtures.py` | Rebuilds the Rust/Python transform cross-check fixture |
| `pc_setup.ps1` | Manual Windows setup for an Eden test mission (the installer does this for `@long_haul`) |

Every debrief tool skips damaged RPT lines instead of failing on them.

```
python3 -m unittest test_transform test_scenario_gen test_score test_replay test_killhouse test_progression test_cas_score -v
```

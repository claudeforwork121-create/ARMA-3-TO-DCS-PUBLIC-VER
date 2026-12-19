# Missions

`tools/scenario_gen.py` writes each generated scenario to `out/<mode>_d<difficulty>_<seed>/`:

| File | |
|---|---|
| `scenario_data.sqf` | what `arma/scenario/scenario_run.sqf` builds and runs |
| `card_jtac.md`, `card_pilot.md` | the briefing cards |
| `answer_key.json` | what `tools/score.py` grades against |

`out/cas_laser_d1_1688/` is a committed example. `tools/killhouse_gen.py` writes kill houses to `killhouse/` (not committed).

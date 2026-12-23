# Configuration

| File | What it holds | Written by |
|---|---|---|
| `transform.json` | DCS lat/lon ↔ Arma metres for the Gori box (identity until calibrated) | `tools/calibrate.py` ([docs/calibration.md](../docs/calibration.md)) |
| `weapon_map.json` | DCS weapon name → Arma ammo class. Candidates are tried in order; `kw:` entries search the loaded mods | by hand |
| `ops_graphics.json` | Kill box, holding points, IPs and TRPs | `tools/ops_graphics.py` |
| `landmarks_template.csv` | Template for calibration landmarks; copy it to `landmarks.csv` | by hand |
| `red_distances.json` | Danger-close distances per weapon | by hand |

The Python tools, the Rust extension and the SQF all read the same files. Copy `transform.json` and `weapon_map.json` into a mission's `bridge\` folder (the installer does this for `@long_haul`).

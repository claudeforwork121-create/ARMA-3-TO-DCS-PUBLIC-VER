# Configuration

| File | What it holds | Written by |
|---|---|---|
| `transform.json` | DCS lat/lon ↔ Arma metres for the Gori box (identity until calibrated) | `tools/calibrate.py` ([docs/calibration.md](../docs/calibration.md)) |
| `weapon_map.json` | DCS weapon name → Arma ammo class. Candidates are tried in order; `kw:` entries search the loaded mods | by hand |
| `ops_graphics.json` | Kill box, holding points, IPs and TRPs | `tools/ops_graphics.py` |
| `landmarks_template.csv` | Template for calibration landmarks; copy it to `landmarks.csv` | by hand |
| *(private repo only)* danger-close distances per weapon | Not in this repo: the source has distribution limits. Without it the scorer treats every weapon as danger close inside 500 m | by hand |
| `scenery_map.json` | DCS scenery type → Arma model, for `tools/scenery_to_tb.py` (matching map). Starter entries only: **VERIFY** the model paths | by hand |
| `tak.example.json` | **Optional TAK feed** (added 23 Dec 2026). Copy to `tak.json` next to `transform.json` to send the DCS aircraft and the JTAC's laser, IR, strobe and smoke to TAK as Cursor-on-Target. `target`: `udp:239.2.3.1:6969` (ATAK/WinTAK on the same network, no server needed) or `tcp:<server>:8087` (a TAK server's plain CoT input; **VERIFY** the port). No `tak.json` = feed off. The bridge's start message says whether it's on | by hand |
| `rover.example.json` | **Optional ROVER feed** (added 23 Dec 2026). Copy to `rover.json` next to `transform.json` to pass the DCS pilot's pod picture from `rover/rover_feed.py` to Arma players' ROVER screen. `listen` (TCP port, default 7781), `fps` (default 4), `chunk`. No `rover.json` = feed off. See [design/rover.md](../docs/design/rover.md) | by hand |

The Python tools, the Rust extension and the SQF all read the same files. Copy `transform.json` and `weapon_map.json` into a mission's `bridge\` folder (the installer does this for `@long_haul`).

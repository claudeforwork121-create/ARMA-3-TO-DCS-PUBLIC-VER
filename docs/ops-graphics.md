# Gori Ops Graphics

*Shared control measures for the DCS-Arma bridge missions, so you and the pilot name the same places from the first mission. Generated 12 Dec 2026 by `tools/ops_graphics.py` from the terrain box (UTM 38N, SW corner 418600 E / 4640400 N, 16 × 16 km). Re-run it after calibration so the Arma positions include the fitted transform.*

![Ops graphics sketch](ops_graphics.png)

## 1. What's in it

| Measure | What it's for |
|---|---|
| **Kill box A1–D4** | 16 cells of 4 × 4 km covering the whole Arma terrain. Columns **A–D west to east**, rows **1–4 south to north** |
| **Keypads 1–9** | Each cell split into nine 1.33 km squares, numbered like a phone keypad: **1 = NW, 3 = NE, 5 = centre, 7 = SW, 9 = SE** (the GARS convention). "C3 keypad 7" means the SW ninth of cell C3 |
| **4 contact points (CPs)** | Holding points for the A-10, 20 km out on the cardinal directions: **MAPLE** (N), **BIRCH** (E), **CEDAR** (S), **ASPEN** (W). DCS only |
| **8 initial points (IPs)** | Attack run starting points, 13 km out every 45°: **ANVIL** (N), **BOLT** (NE), **CHISEL** (E), **DRILL** (SE), **FORGE** (S), **GAUGE** (SW), **LATHE** (W), **RIVET** (NW). DCS only |
| **9 target reference points (TRPs)** | The interior kill-box corners, TRP 01 (NW) to TRP 09 (SE). **TRP 05 is the box centre and the default ECHO point** for keyhole holding |

## 2. Coordinates

MGRS and the A-10C CDU format (degrees and decimal minutes). Arma x, y are box-local metres before calibration.

| Name | Type | MGRS | Lat/long (DDM) | Kill box | Arma x, y |
|---|---|---|---|---|---|
| **MAPLE** | CP | 38T MM 26600 68400 | N42 09.858 E044 06.686 | — | 8000, 28000 (off map) |
| **BIRCH** | CP | 38T MM 46600 48400 | N41 59.148 E044 21.321 | — | 28000, 8000 (off map) |
| **CEDAR** | CP | 38T MM 26600 28400 | N41 48.244 E044 06.985 | — | 8000, -12000 (off map) |
| **ASPEN** | CP | 38T MM 06600 48400 | N41 58.924 E043 52.353 | — | -12000, 8000 (off map) |
| **ANVIL** | IP | 38T MM 26600 61400 | N42 06.075 E044 06.739 | — | 8000, 21000 (off map) |
| **BOLT** | IP | 38T MM 35792 57592 | N42 04.066 E044 13.433 | — | 17192, 17192 (off map) |
| **CHISEL** | IP | 38T MM 39600 48400 | N41 59.117 E044 16.251 | — | 21000, 8000 (off map) |
| **DRILL** | IP | 38T MM 35792 39207 | N41 54.132 E044 13.554 | — | 17192, -1192 (off map) |
| **FORGE** | IP | 38T MM 26600 35400 | N41 52.027 E044 06.933 | — | 8000, -5000 (off map) |
| **GAUGE** | IP | 38T MM 17407 39207 | N41 54.030 E044 00.256 | — | -1192, -1192 (off map) |
| **LATHE** | IP | 38T MM 13600 48400 | N41 58.972 E043 57.422 | — | -5000, 8000 (off map) |
| **RIVET** | IP | 38T MM 17407 57592 | N42 03.963 E044 00.102 | — | -1192, 17192 (off map) |
| **TRP 01** | TRP | 38T MM 22600 52400 | N42 01.189 E044 03.908 | B4-7 | 4000, 12000 |
| **TRP 02** | TRP | 38T MM 26600 52400 | N42 01.212 E044 06.806 | C4-7 | 8000, 12000 |
| **TRP 03** | TRP | 38T MM 30600 52400 | N42 01.234 E044 09.705 | D4-7 | 12000, 12000 |
| **TRP 04** | TRP | 38T MM 22600 48400 | N41 59.028 E044 03.939 | B3-7 | 4000, 8000 |
| **TRP 05** | TRP | 38T MM 26600 48400 | N41 59.051 E044 06.836 | C3-7 | 8000, 8000 |
| **TRP 06** | TRP | 38T MM 30600 48400 | N41 59.073 E044 09.733 | D3-7 | 12000, 8000 |
| **TRP 07** | TRP | 38T MM 22600 44400 | N41 56.867 E044 03.971 | B2-7 | 4000, 4000 |
| **TRP 08** | TRP | 38T MM 26600 44400 | N41 56.890 E044 06.866 | C2-7 | 8000, 4000 |
| **TRP 09** | TRP | 38T MM 30600 44400 | N41 56.911 E044 09.762 | D2-7 | 12000, 4000 |

## 3. How to use them on the radio

- **Holding:** "HAWG, hold at **MAPLE**, block 140–160." (Pick the block from the DCS map so it clears terrain and the threat rings.)
- **Keyhole:** "Maintain **ECHO 8**" = stay at least 8 NM from TRP 05.
- **Attack geometry:** "From **CHISEL**, heading 270, target **C3 keypad 4**."
- **Talk-on start:** "From **TRP 06**, 1,200 m north, the treeline running east-west."
- **Lines 1–3 of the 9-line:** IP name, heading from IP, distance from IP to target. The generator's mission card pre-computes these for each target.

## 4. Survey the TRPs (when your PC's back)

The TRPs are geometric grid corners, not chosen by terrain, because I couldn't see the map from here. In one session:
1. Fly or walk to each TRP in Arma and in DCS.
2. Write a one-line description of what's there (road junction, river bend, building, open field) in `docs/ops_graphics.csv`, `note` column.
3. If a TRP sits somewhere useless (middle of a featureless field), move it to the nearest clear feature in `tools/ops_graphics.py` and re-run.
4. Check that IP and CP altitudes clear the terrain north of Gori, which rises toward the mountains.

## 5. Files

| File | Use |
|---|---|
| `config/ops_graphics.json` | Read by the scenario generator and the scoring tool |
| `docs/ops_graphics.csv` | Print for the kneeboard |
| `docs/ops_graphics.png` | Kneeboard sketch |
| `arma/ops_graphics_markers.sqf` | Run once on the Arma server: kill-box outlines and TRP markers on the map |
| `dcs/ArmaBridge_OpsGraphics.lua` | DO SCRIPT at mission start: F10 map marks for every point in DCS |

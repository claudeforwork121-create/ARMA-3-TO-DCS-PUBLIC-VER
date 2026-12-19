# Georgia terrain for the DCS bridge

Checked 16 Dec 2026. The bridge needs an Arma map whose ground matches DCS's Caucasus map, so a DCS bomb lands on the same field, road or building in both games. Fictional Georgia-style maps (Chernarus, Korsac, Berzan) don't work for that; only real-world terrains do.

## The candidates: PMC Real World Data Terrains

PMC Tactical makes real-world Arma 3 terrains with satellite texture from ArcGIS World Imagery. Five are in Georgia, and all five are on DCS's free Caucasus map:

| Terrain | Size | Satellite texture | Download | Notes |
|---|---|---|---|---|
| **PMC Georgia Tskhinvali** v0.1 | 81 × 81 km | 2 m/pixel | 1.03 GB torrent | Page link centred near 42.227 N, 43.940 E. **Should cover Gori** (see below) |
| PMC Georgia Sokhumi v0.2 | 81 × 81 km | 1 m/pixel | 3.01 GB torrent | Best detail; Sukhumi-Babushara airfield is a DCS base |
| PMC Georgia Poti v0.1 | ? | ? | 399 MB torrent | Coast; Senaki and Kobuleti airfields nearby in DCS |
| PMC Georgia Ochamchire v0.1 | ? | ? | 1.06 GB torrent | Coast between Sokhumi and Poti |
| PMC Georgia Tbilisi v0.1 | ? | ? | 1.02 GB torrent | Eastern edge of the DCS map |

- Downloads: <https://www.pmctactical.org/arma3/downloads.php>, under **Georgia**. Torrent magnet links only, no Steam Workshop.
- Required addon: CUP Terrains (core), which is already in the shared preset.
- Manuals: `pmctactical.org/arma3/manual-pmc-georgia-<name>.php`.
- **Caveats:** these are v0.1/v0.2 releases. They're real elevation and satellite imagery, but expect fewer buildings and objects than Chernarus. The PMC site has warned it may shut down if its hosting fees aren't paid, so download early.

## Recommendation: PMC Georgia Tskhinvali, keep the Gori box

Gori sits about 27 km south and 15 km east of the Tskhinvali page's map point. If that point is the terrain's centre, the 81 km square reaches about 40 km each way, so the whole 16 km Gori box fits inside with about 5 km to spare on the south side. **VERIFY in game** (first check below). If the box doesn't fit, slide it north with `calibrate.py origin` or switch to Sokhumi.

**Sokhumi is the fallback,** and arguably the better map: 1 m texture and a DCS airfield inside the map. Moving there means re-running `calibrate.py origin` and `ops_graphics.py` for a new box. It's about 10 minutes of work.

## Setup

1. Download the terrain's `.7z` with a torrent client and extract it, e.g. to `<Arma 3>\!Workshop\..\@pmc_georgia_tskhinvali` or any folder.
2. Arma 3 Launcher → **Mods → … → Add local mod** → that folder. Enable it with CUP Terrains Core.
3. Eden: the terrain shows in the map list. Note the exact `worldName` (debug console: `copyToClipboard worldName`).

## First checks (in game)

1. **Does it cover Gori?** Fly or teleport over the map and find Gori (town on the Mtkvari river, the E60 highway and the rail line running east–west through it). Then in the debug console: `copyToClipboard str getPosASL player` at Gori's centre. If Gori is more than 8 km inside every map edge, the box fits.
2. **Calibrate** (README "Calibration"): 10–20 landmarks with DCS lat/lon and Arma x/y. `calibrate.py fit` fits any offset, rotation or scale, so the terrain's own origin doesn't matter. Target RMS under 5 m.
3. **Ops graphics:** `python tools/ops_graphics.py --transform config/transform.json`, then re-copy `arma/ops_graphics_markers.sqf`.
4. Elevation: the calibration report's "Ground height Arma−DCS" column shows where the two games disagree on height. Big differences affect line of sight for lasers.

## Alternatives considered

- **Build the Gori box in Terrain Builder** (SRTM elevation + OpenStreetMap + satellite). It's the perfect match, but weeks of work.
- **Chernarus 2020 with mismatched ground.** Fine for the campaign and the AI pilot, but useless for talk-ons with a DCS pilot.
- Reforger has Georgia maps (Ananuri Grey Zone, Berzan), but they're for Arma Reforger, not Arma 3.

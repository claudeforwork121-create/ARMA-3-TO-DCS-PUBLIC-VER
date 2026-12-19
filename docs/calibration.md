# Terrain box and calibration

The bridge maps every position between DCS (latitude/longitude on its Caucasus map) and Arma (metres on the Arma terrain). `config/transform.json` holds that mapping. `tools/calibrate.py` measures it, and the Python tools and the Rust extension both read it.

## The box

16 × 16 km centred on Gori (41.985° N, 44.115° E). The choice is provisional.

```
UTM zone 38N
SW corner  418600 E, 4640400 N
NE corner  434600 E, 4656400 N
```

Before building anything in Arma, fly the box in DCS and check that the river, highway, rail line and Gori's town edge are where the real ones are. To move or resize it:

```
python3 tools/calibrate.py origin --lat <centre lat> --lon <centre lon> --size 16000 --out config/transform.json
```

**Arma terrain:** PMC Georgia Tskhinvali ([setup/georgia-terrain.md](setup/georgia-terrain.md)). Calibration absorbs its own origin. The alternative is a terrain built from SRTM and OpenStreetMap data cropped to exactly this box in UTM 38N, so that Arma x = easting − 418600 and y = northing − 4640400. If the Arma terrain matched the real world perfectly, the transform would stay at identity. Calibration measures and corrects the difference between the two games' maps.

## Calibrating (once the Arma terrain is installed)

1. Copy `config/landmarks_template.csv` to `config/landmarks.csv`.
2. Pick **10–20 sharp points spread over the whole box**: bridge ends, road junctions, rail crossings, field corners. Don't take them all along one road or river: points in a line can't pin down the map's shape. The tool notices and falls back to a simpler fit.
3. For each point:
   - **DCS:** lat/lon from the F10 map or the mission editor (decimal or degrees-minutes-seconds), plus the ground altitude if shown.
   - **Arma:** stand exactly on it and run `copyToClipboard str getPosASL player` in the debug console. The first two numbers are x and y; the third is the ground height.
4. Run:
   ```
   python3 tools/calibrate.py fit --landmarks config/landmarks.csv --transform config/transform.json
   ```
5. Read the report:

   | Line | Meaning |
   |---|---|
   | `PASS` | RMS under 5 m, with at least 4 landmarks checked against each other |
   | `NOT CHECKED` | fewer than 4 landmarks, so any fit looks perfect. Add more |
   | `FAIL` | the map came out stretched, rotated or kilometres off, so a landmark is wrong or mistyped. **Nothing is written** (`--force` overrides) |
   | `<- check` | a landmark that disagrees with the rest. Re-measure it, or set `use` to `n` |
   | leave-one-out | how well the fit predicts a point it didn't see. Much worse than the RMS means add landmarks |
   | ground height Arma−DCS | where the two games disagree on elevation (it affects line of sight) |

6. Spot-check any point:
   ```
   python3 tools/calibrate.py convert --transform config/transform.json --ll 41.9852 44.1124
   python3 tools/calibrate.py convert --transform config/transform.json --arma 8000 8000
   ```

Then copy `config/transform.json` into the mission's `bridge\` folder (the installer does this for `@long_haul`), and re-run `tools/ops_graphics.py --transform config/transform.json` so the kill box and TRPs line up.

# First boot

The goal for the first night: every part either works, or tells you exactly what's wrong. Plan on about 2 hours, mostly download time. Paste each result file to Claude as you go.

Nothing in this project has run inside Arma or DCS yet. Expect a few fixes on the first night. The self-test exists so that each one is a quick, specific fix.

## 0. Before the PC is back (optional)

- Steam: subscribe to both presets in `docs/` (Shared + Client Only) so the ~116 GB download is done before you want to play.
- Install Python 3.11 (python.org, tick **Add to PATH**) and TeamSpeak 3 (for ACRE2).
- Download PMC Georgia Tskhinvali (torrent, 1 GB) from pmctactical.org: `docs/Georgia Terrain.md`.

## 1. Install (about 30 min, mostly downloads)

1. Arma 3 Launcher → **Mods → Preset → Import** both `docs\Arma Preset - Shared.html` and `docs\Arma Preset - Client Only.html`. Let Steam finish.
2. Put the PMC Georgia terrain .7z files in Downloads (`docs/Georgia Terrain.md`).
3. Double-click **`install\Install Long Haul.bat`**. It installs Python if needed, the voice packages and Whisper model, Piper and its voice, `@bridge`, `@long_haul` and the terrain, then makes the launchers in a **Long Haul** folder on the Desktop. Fix any TODO it lists and run it again.

## 2. Self-test (5 min)

**Play Long Haul** → Editor → any map → one BLUFOR player → Play. Turn on **Addon Options → Operation Long Haul → Run in any mission**. The self-test runs by itself a few seconds in, or press **Ctrl+Shift+F9**. **Paste the PASS / WARN / FAIL list (it's on your clipboard) to Claude.** FAILs get fixed first. WARNs are usually a class-name swap.

## 3. (old manual way, only if the installer can't run)

`tools\pc_setup.ps1 -DllZip <zip> -Mission <folder> -AiCas -Campaign -Voice -SelfTest` still works for an Eden mission folder.

## 4. AI pilot, text mode (15 min)

With the mission still running, open a command prompt in the repo's `voice` folder and run `python service.py --text` (or skip Arma entirely with **Practice (no Arma)**).

Type a 9-line on a 6-digit grid about 2 km from you, `readback correct`, wait for "in from the …", then `cleared hot`. Watch the A-10 make the run. Then:

```
python ..\tools\cas_score.py "<newest .rpt in %LOCALAPPDATA%\Arma 3>" --voice-log cas_log.txt
```

Then a talk-on: press **Ctrl+T** to see his pod. Send a 9-line with "talk-on" as line 6, then talk him on ("from your crosshairs, north two hundred", "what do you see", "that's your target"). He reads back the captured grid. Fumble on purpose too (say "uh", "clear hot", give half a 9-line) and check he coaches you.

## 5. AI pilot, voice (15 min)

Double-click **AI Pilot**. Hold Caps Lock and talk.

## 6. ISR drone (10 min)

**AI Pilot - drone (buddy night)**, or `python service.py --text --isr` to type.

`Overlord, launch` → `orbit my position` → `slew TRP 3` or a grid → `track` → `BDA` → `RTB`.

## 7. Then, in this order

1. Phase 0 tests 1–8 for the DCS bridge (`phase0/README.md`); your buddy runs the DCS ones.
2. Phase 0 tests 9–14 for the AI pilot (`AI CAS Pilot Design.md` section 11).
3. Kill house (`arma/killhouse/README.md`).
4. Replays: Drewski Replay Tools → **Mission recorder** → `firstboot\mission.sqm` → **Install recorder**. Play, then **Replay converter** on the RPT.
5. Campaign in Eden (`arma/campaign/README.md`): haul one crate, request one vehicle, start "Establish the FOB" from the box and clear it.
6. **The real thing, Antistasi Ultimate:** Play Long Haul already loads `@long_haul`. Follow `mod/README.md` for the lobby settings, the HQ, then "Establish Main here".

## Known gaps (not fixable before the PC is back)

| Gap | Why | What happens meanwhile |
|---|---|---|
| Arma terrain for the DCS Gori box | PMC Georgia Tskhinvali is the pick (`docs/Georgia Terrain.md`); it needs downloading by torrent, checking that it covers Gori, and calibrating | Until then, DCS bombs land at the right coordinates on different ground |
| `weapon_map.json`: GBU-31, Mk-84, CBUs | Need the in-game class dump | Those use the Mk-82 fallback and log `AMMO_MISSING` |
| Anything marked **VERIFY** | Needs the game | The self-test or the first-run checks catch it |

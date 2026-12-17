# First boot

The goal for the first night: every part either works, or tells you exactly what's wrong. Plan on about 2 hours, mostly download time. Paste each result file to Claude as you go.

Nothing in this project has run inside Arma or DCS yet. Expect a few fixes on the first night. The self-test exists so that each one is a quick, specific fix.

## 0. Before the PC is back (optional)

- Steam: subscribe to both presets in `docs/` (Shared + Client Only) so the ~116 GB download is done before you want to play.
- Install Python 3.11 (python.org, tick **Add to PATH**) and TeamSpeak 3 (for ACRE2).
- Download PMC Georgia Tskhinvali (torrent, 1 GB) from pmctactical.org: `docs/Georgia Terrain.md`.

## 1. Mods and the DLL (20 min plus downloads)

1. Arma 3 Launcher → **Mods → Preset → Import** both `docs/Arma Preset - Shared.html` and `docs/Arma Preset - Client Only.html`. Let Steam finish.
2. GitHub → **ARMA-3-TO-DCS-PUBLIC-VER** repo → **Actions** → latest green **CI** run → download **bridge-dll-windows**. (The private repo's Actions are turned off for billing reasons; the public one builds the same DLL.)
3. Launcher → **Parameters → BattlEye: OFF**.

## 2. Test mission

In Eden on **Chernarus 2020** (or Altis for a quick look): one BLUFOR player on open ground. Save it as `firstboot`. For the campaign test, also add:
- markers `camp_main` (a far corner) and `camp_fob` (near you)
- two crates named `camp_main_box` and `camp_fob_box`

## 3. One command

From the repo folder in PowerShell:

```
powershell -ExecutionPolicy Bypass -File tools\pc_setup.ps1 -DllZip "$env:USERPROFILE\Downloads\bridge-dll-windows.zip" -Mission "<the firstboot mission folder>" -AiCas -Campaign -Voice -SelfTest
```

It installs `@bridge\bridge_x64.dll`, copies the bridge, AI CAS, ISR, progression, campaign and self-test scripts into the mission, installs the voice packages, runs every Python test, then waits while you:

4. Enable `@bridge` in the Launcher (**Mods → … → Add local mod →** `<Arma 3>\@bridge`), start Arma, open `firstboot`, press **Play**.
5. Wait for the **SELF-TEST** hint (about 5 s). Press Enter in PowerShell.

Result: `selftest_result.txt` in the repo folder. **Paste it to Claude.** FAILs get fixed first. WARNs are usually a class-name swap.

## 4. AI pilot, text mode (15 min)

With the mission still running:

```
cd voice
python service.py --text
```

Type a 9-line on a 6-digit grid about 2 km from you, `readback correct`, wait for "in from the …", then `cleared hot`. Watch the A-10 make the run. Then:

```
python ..\tools\cas_score.py "<newest .rpt in %LOCALAPPDATA%\Arma 3>" --voice-log cas_log.txt
```

Then a talk-on: press **Ctrl+T** to see his pod. Send a 9-line with "talk-on" as line 6, then talk him on ("from your crosshairs, north two hundred", "what do you see", "that's your target"). He reads back the captured grid. Fumble on purpose too (say "uh", "clear hot", give half a 9-line) and check he coaches you.

## 5. AI pilot, voice (15 min)

Download Piper (Windows zip) and one voice (`en_US-ryan-medium.onnx` + `.onnx.json`) from github.com/rhasspy/piper releases into `C:\piper`.

```
python service.py --piper C:\piper\piper.exe --voice C:\piper\en_US-ryan-medium.onnx --ptt "caps lock"
```

Hold Caps Lock and talk. The first run downloads Whisper's `small.en` model (~500 MB).

## 6. ISR drone (10 min)

```
python service.py --text --isr
```

`Overlord, launch` → `orbit my position` → `slew TRP 3` or a grid → `track` → `BDA` → `RTB`.

## 7. Then, in this order

1. Phase 0 tests 1–8 for the DCS bridge (`phase0/README.md`); your buddy runs the DCS ones.
2. Phase 0 tests 9–14 for the AI pilot (`AI CAS Pilot Design.md` section 11).
3. Kill house (`arma/killhouse/README.md`).
4. Replays: Drewski Replay Tools → **Mission recorder** → `firstboot\mission.sqm` → **Install recorder**. Play, then **Replay converter** on the RPT.
5. Campaign in Eden (`arma/campaign/README.md`): haul one crate, request one vehicle, start "Establish the FOB" from the box and clear it.
6. **The real thing, Antistasi Ultimate:** download **long-haul-mod** from the same Actions run, add `@long_haul` as a local mod, and follow `mod/README.md` (lobby settings, HQ, then "Establish Main here").

## Known gaps (not fixable before the PC is back)

| Gap | Why | What happens meanwhile |
|---|---|---|
| Arma terrain for the DCS Gori box | PMC Georgia Tskhinvali is the pick (`docs/Georgia Terrain.md`); it needs downloading by torrent, checking that it covers Gori, and calibrating | Until then, DCS bombs land at the right coordinates on different ground |
| `weapon_map.json`: GBU-31, Mk-84, CBUs | Need the in-game class dump | Those use the Mk-82 fallback and log `AMMO_MISSING` |
| Anything marked **VERIFY** | Needs the game | The self-test or the first-run checks catch it |

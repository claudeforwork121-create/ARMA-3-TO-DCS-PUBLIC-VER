# ROVER feed: the DCS pod picture on Arma screens (23 Dec 2026)

The other direction from the mirrored units. Mirrored units put Arma soldiers and vehicles into DCS, so the A-10C's targeting pod and the AH-64D's TADS can see them (Phase 0 Test 13). The ROVER feed sends **what the pilot's pod or TADS sees** back to the ground, the way a real JTAC watches a pod's video downlink on a ROVER terminal.

Nothing here has run in DCS or Arma yet. Everything is tested offline (below).

## How it works

```
DCS pilot's PC                              Arma server                     Arma players
DCS draws the pod MFD as an exported  -->   bridge DLL (rover.rs):    -->   bridge_rover.sqf puts the
viewport in a corner of its window          newest frame only, as           pieces together and sends
rover_feed.py grabs it 4x a second,         base64 pieces, at most          the frame only to players
320x320 JPEG, callsign and UTC on it        4 a second                      with the screen open; a
   |                                                                        web-browser control
   +--> http://<pilot PC>:8090/  (any phone or browser on the network, no Arma needed)  shows it
```

1. **Pilot's PC.**
   - Copy `dcs/MonitorSetup/ArmaBridge_ROVER.lua` to `Saved Games\DCS\Config\MonitorSetup\` and choose it in Options > System > Monitors.
   - It draws the A-10C's two MFCDs (or the AH-64D pilot's two MPDs) as 512 × 512 squares along the bottom-left of the DCS window.
   - Run, with the address of the Arma server and the port from its `rover.json`:
     ```
     pip install pillow mss
     python rover\rover_feed.py --preset right-mfcd --callsign "HAWG 11" --bridge <arma-server>:7781
     ```
   - Put the pod page on the MFCD you named (`left-mfcd`/`right-mfcd`; Apache: `plt-lmpd`/`plt-rmpd`). `--region x,y,w,h` takes any other part of the screen.
   - `--demo` sends a moving test picture with no DCS. Use it to test the whole chain first.
2. **Arma server.**
   - Copy `config/rover.example.json` to `rover.json` next to `transform.json`.
   - The bridge's start message then says `ROVER feed on tcp 7781`. Open that TCP port to the pilot's PC.
   - `"bridge" callExtension "rover_stats"` gives `[frames in, frames passed to Arma, bad connections]`.
3. **Arma players, in cTab** (changed 23 Dec 2026: cTab is the main screen).
   - **Where it shows.** The pod appears on every tablet's **helmet-cam page** as **"<pilot> TGP"** (A-10C) or **"<pilot> TADS"** (AH-64D). The name comes from DCS, or from `rover_callsign`.
   - **How it gets there.** A hidden, invisible stand-in under the DCS jet carries cTab's helmet-cam item (`ItemcTabHCam`). This is the same trick the AI pilot's "HOG 11 TGP" uses (`ai_cas_rover.sqf`), checked against cTab's source (`cTab_fnc_updateLists`, `cTab_fnc_createHelmetCam`).
   - **What opening it shows, in two layers:**
     - **Arma's own view of the pod.** cTab's camera flies from the jet to where the DCS sight meets the Arma ground (`bridge_podLook`, worked out on the server from the calibrated sight angles), in white hot by default. If DCS gives no sight angles (the A-10C pod may not be readable), it looks 30° below the nose, 3 km out. This layer works without the screen-grab script, and it shows the real Arma units.
     - **The real DCS picture on top.** While frames from `rover_feed.py` arrive, a web-browser control sits exactly over cTab's video and shows them. If they stop for 3 s, it comes off and Arma's view shows again.
   - **Frames go only to players who have that feed open.**
   - **The stand-alone screen** (scroll wheel **ROVER: watch the pod**, tablet-sized at the bottom-right, with **NO SIGNAL** when frames stop) is only there **when cTab isn't loaded**. `rover_standalone` changes that. `rover_items` limits who can open it.
4. **Anyone else**, such as a phone, a second monitor or a spectator: open `http://<pilot's PC>:8090/` in a browser. That stream comes straight from the pilot's PC and doesn't touch Arma.

## Formats

- **Pilot's PC → DLL (TCP).** Each frame is `"ROV1"`, then `seq` (u32), `width` (u16), `height` (u16) and `length` (u32), all little-endian, then the JPEG.
  - Limits: at most 256 kB and 2048 × 2048.
  - A new connection replaces the old one, so a restarted feed just takes over.
- **DLL → Arma (callback `bridge`, `rover`).** Each piece is `[seq, i, n, w, h, "base64"]`, with pieces of at most `chunk` characters (default 6000; Arma's callback text is limited).
  - The DLL sends only the newest frame, and never the same frame twice.
- **Arma server → players.** `remoteExecCall ["bridge_fnc_roverShow", viewers]` with `[seq, w, h, "whole base64"]`.
- **The page.** `rover.html` is in the mod at `\lh\main\rover\` and in `arma/bridge/` for missions without the mod. Frames go in with `ctrlWebBrowserAction ["ExecJS", "show(...)"]`. It loads nothing from the network.

## Why this way

- **Arma can't put a picture from memory on a screen** except through its web-browser control (`CT_WEBBROWSER`, type 106). So the picture travels as base64 and the page shows it as a `data:` image.
- **No external URL.** Pointing the browser control straight at the pilot's PC would need `allowExternalURL`. The wiki marks that experimental, and it asks each player for permission. Pushing frames through the bridge avoids both, and needs no new port on the players' side.
- **Only viewers get frames.** A 320 × 320 frame is about 10–20 kB of JPEG, or about 15–27 kB as base64. At 4 frames a second that's roughly 60–110 kB/s per player watching, and nothing for anyone else. Over the internet, drop `fps` in `rover.json` to 2.
- **The pilot installs a script, not a mod.** Grabbing the screen is the only way to get the pod picture out of DCS: no DCS API gives it. It's the one thing that has to run on the pilot's PC, as with the Apache's Export.lua.

## Settings

| Where | Key | Default | Meaning |
|---|---|---|---|
| `rover.json` | `listen` | 7781 | TCP port for the pilot's feed |
| | `fps` | 4 | most frames a second passed to Arma (0.5–15) |
| | `chunk` | 6000 | base64 characters per callback (1000–9000, multiple of 4) |
| `bridge_cfg` | `rover` | true | the scroll-wheel actions |
| | `rover_items` | `[]` | item classes needed to open the stand-alone screen; empty = anyone |
| | `rover_standalone` | `"auto"` | stand-alone screen: `"auto"` = only without cTab, `true`, `false` |
| | `rover_callsign` | pilot's DCS name | the feed's name on cTab's helmet-cam page (plus TGP or TADS) |
| | `rover_side` | `west` | side of the hidden stand-in (cTab lists only its own side's cameras) |
| | `rover_fov`, `rover_pip` | 0.25, 2 | cTab pod camera: field of view; PiP mode (2 white hot, 7 black hot, 0 TV) |
| | `rover_page` | `""` | a page to load instead of the control's own URL, e.g. a mission's `rover.html` (**VERIFY** that `LoadFile` takes a mission path) |
| | `rover_class` | `LH_RoverBrowser` | the control class (mod config, or the snippet below) |
| `rover_feed.py` | `--fps`, `--size`, `--quality` | 4, 320x320, 55 | picture rate, size and JPEG quality |

**Without the mod**, the control class can go in the mission's `description.ext` (**VERIFY** that `ctrlCreate` finds a class there):

```
class LH_RoverBrowser { idc = -1; type = 106; style = 0; x = 0; y = 0; w = 0.4; h = 0.5; url = ""; };
```

Then set `bridge_cfg` `rover_page` to the mission's copy of `rover.html`.

## Tested here

- **Pilot's PC** (`rover/tests/test_rover_feed.py`):
  - frame header;
  - presets;
  - JPEG size;
  - end to end with a fake bridge: three frames in order, plus the browser page, `/pod.jpg` and the MJPEG stream;
  - no bridge running.
- **DLL** (`extension/src/rover.rs`):
  - base64 against the standard;
  - pieces joining back;
  - config checks;
  - junk and cut-off frames refused;
  - newest frame only, at the rate, with a second feed taking over.
- **Arma** (`arma/bridge/tests/test_rover.py`, SQF-VM):
  - cTab camera aim (sight point, or 30° below the nose);
  - pieces in any order;
  - a newer frame dropping an unfinished one;
  - junk pieces.

## VERIFY in game

- `CT_WEBBROWSER` on the stable branch (the wiki lists it at 2.20), and the `allowedHTMLLoadURIs` entry format in the mod config.
- In cTab: the "TGP"/"TADS" feed is listed; cTab's camera can be moved off the hidden stand-in; a browser control made inside cTab's tablet dialog sits on top of its video and follows it.
- `ExecJS` with ~20 kB of text per call, 4 times a second, without a stutter.
- How a 20 kB `remoteExecCall` string does on a dedicated server with several viewers.
- DCS exported viewports still drawn on the desktop window while the pilot flies in VR.
- The AH-64D pilot MPD viewport names (`PLT_LMPD`, `PLT_RMPD`).
- The frame-rate cost of the exported viewports in DCS.
- That the A-10C's TGP page actually shows on the exported MFCD.

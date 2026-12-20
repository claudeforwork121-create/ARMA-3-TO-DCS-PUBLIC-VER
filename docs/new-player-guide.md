# New player guide

Never touched this project before? Start here. You don't need to know any code.

## What you need

- **Windows PC** with Arma 3 on Steam. A decent GPU helps (the voice pilot runs on your PC too).
- **A microphone.** You talk to the AI pilot with push-to-talk (hold Caps Lock).
- **Optional: a friend with DCS World** and the A-10C, if you want a human pilot instead of the AI one.
- About **120 GB free** for the mods, plus ~2 GB for the voice models and terrain.

## Install (about 15 minutes of clicking, plus download time)

1. **Get the files.** On this page click **Code → Download ZIP**, then unzip it anywhere (Desktop is fine).
2. **Get the mods.** Open the Arma 3 Launcher → **Mods → Preset → Import**, and import both files in `docs\`:
   `Arma Preset - Shared.html` and `Arma Preset - Client Only.html`. Steam downloads them for you.
   This is the only step Steam won't let a script do.
3. **Get the map (optional but recommended).** The Georgia terrain comes from [PMC Tactical](https://www.pmctactical.org/arma3/downloads.php) as torrents. Download *Tskhinvali* and *PMC Terrain Data* with a torrent client (e.g. qBittorrent). Leave the `.7z` files in Downloads; don't unzip them.
4. **Run the installer.** Double-click `install\Install Long Haul.bat`. It finds Arma, installs Python if needed, downloads the voice and speech models, the bridge and the `@long_haul` mod, unpacks the terrain, and puts a **Long Haul** folder on your Desktop.
   Run it again any time; it only fixes what's missing.

## Play

From the **Long Haul** folder on your Desktop:

| Launcher | Use it for |
|---|---|
| **Practice (no Arma)** | Type your calls to the pilot and learn the flow. Start here. |
| **Play Long Haul** | Arma with every mod loaded. |
| **AI Pilot** | Solo nights: the voice pilot. Start it alongside Arma. |
| **AI Pilot - drone** | Nights a DCS friend is flying: your calls go to the ISR drone. |
| **Debrief last session** | Your hits, clearance discipline and mistakes caught. |

The first time in game, the self-test runs on its own and prints a PASS / WARN / FAIL list. If anything fails, that list says what to fix. Press **Ctrl+Shift+F9** to run it again.

## Talking to the pilot

The full phrase list is in [voice/README.md](../voice/README.md). The short version: check him in, send a 9-line, say **"readback correct"**, then **"cleared hot"** when he calls IN. **"Abort"** stops him at any time. Fumbles are fine; he asks for what he missed.

If you lase the target, keep his run-in heading off the line between you and the target. He'll warn you in his readback and suggest a better heading if you don't.

## Something wrong?

- **Pilot doesn't hear you:** check your default Windows mic, and hold Caps Lock the whole call.
- **Self-test says the extension failed:** BattlEye must be off. Use the **Play Long Haul** launcher, which turns it off.
- **Pod view is black (Ctrl+T):** turn on picture-in-picture in Arma's video options.
- **Missing addon errors on the map:** grab the optional PMC AGS packs from the same download page.

Still stuck? Open an issue on GitHub with your `selftest_result.txt` attached.

# Install

1. Get this repo onto the gaming PC: **Code → Download ZIP** and unzip it, or `git clone` / `git pull`.
2. Arma 3 Launcher → **Mods → Preset → Import** `docs\Arma Preset - Shared.html` and `docs\Arma Preset - Client Only.html`. Let Steam download them. This is the one step Steam won't let a script do.
3. Optional, for the DCS bridge's real-world map: put `pmc_georgia_tskhinvali_v0.1.7z` and PMC Terrain Data (torrents from pmctactical.org/arma3/downloads.php) in Downloads.
4. Double-click **`install\Install Long Haul.bat`**.

It finds or fetches everything else, and it's safe to run again any time: it only does what's missing, and it picks up a newer build. At the end you get a **Long Haul** folder on the Desktop:

| Launcher | What |
|---|---|
| Play Long Haul | Arma with every mod loaded, BattlEye off (needed for the bridge DLL) |
| AI Pilot | The voice pilot. Hold Caps Lock to talk |
| AI Pilot - drone (buddy night) | Your calls task the ISR drone; your buddy flies in DCS |
| Practice (no Arma) | Type 9-lines and talk-ons against a simulated Arma |
| Debrief last session | Hits, clearance discipline, mistakes you caught, your fumbles |

In game: **Ctrl+T** shows the pilot's pod, **Ctrl+Shift+F9** runs the self-test, and **Addon Options → Operation Long Haul** has the settings: run in any mission, campaign on/off, connect to DCS.

Anything the installer couldn't do is listed at the end as TODO with what to do about it. The log is in `%LOCALAPPDATA%\LongHaul\install_log.txt`.

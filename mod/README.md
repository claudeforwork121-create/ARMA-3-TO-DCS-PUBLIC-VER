# @long_haul: the mod that runs Long Haul inside Antistasi Ultimate

Antistasi Ultimate's missions ship packed inside its mod, so there's no `init.sqf` to edit. This small mod carries the project's scripts and starts them itself.

## What it does

- Waits for Antistasi's server setup to finish (`serverInitDone`, from Antistasi's `fn_initServer.sqf`), then runs:
  - Bivouac progression
  - the AI CAS pilot, the ISR drone and the pod view (Ctrl+T)
  - the Long Haul campaign: Main/FOB, logistics, the 15 operations and the flag unlocks
- Forces the survivability settings (ACE medical, the same values as `arma/campaign/cba_settings.sqf`) on the server.
- Stays idle in a mission that carries its own copy of the scripts (Eden test missions set up by `pc_setup.ps1`), or with no Antistasi running. To use it elsewhere anyway, put `LH_force = true;` in that mission's `init.sqf`.
- Scripts are read from `\lh\main\` inside the PBO (`LH_root`). The mission-folder copies use `LH_root = ""`.

## Get it

GitHub → **ARMA-3-TO-DCS-PUBLIC-VER** → **Actions** → latest green CI run → artifact **long-haul-mod**. Unzip it so you have `<anywhere>\@long_haul\addons\lh_main.pbo`. The CI builds it with HEMTT from `mod/` plus `arma/ai_cas`, `arma/campaign` and `arma/progression`.

Arma 3 Launcher → **Mods → … → Add local mod →** `@long_haul`. Load it together with CBA_A3, ACE3, RHS, Antistasi Ultimate and `@bridge` (the AI pilot needs the DLL; BattlEye off).

## First Antistasi session

1. Lobby parameters:
   - **Unlock threshold: no unlocks.** Bivouac is the only arsenal.
   - **Support points: 1.** The AI pilot is your air support.
   - Loot crates: your choice.
2. Pick your HQ as usual. The **FOB crate** appears next to it.
3. Drive 4 km or more from the HQ to where you want the rear base, then use **Establish Main (rear base) here** from your action menu. The Main crate appears there.
4. Main crate: the operations board, **Start operation: Establish the FOB**.
5. RPT lines to check: `[LH] starting (antistasi=true)`, `[CAMP]|…|INIT|…antistasi=true`, `[CAS]|…|INIT|`.

## Build it yourself (optional)

Install [HEMTT](https://github.com/BrettMayson/HEMTT), copy `arma\ai_cas`, `arma\campaign` and `arma\progression` into `mod\addons\main\`, then run `hemtt build` in `mod\`.

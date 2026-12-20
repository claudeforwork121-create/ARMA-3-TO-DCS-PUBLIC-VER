# Operation Long Haul (campaign core)

Design: `../../docs/design/campaign.md`.

| File | What |
|---|---|
| `cba_settings.sqf` | Survivability (ACE medical): put it in the mission root |
| `camp_init.sqf` | Main and FOB, logistics runs, losing hauled kit on death, the operations board, AI CAS / ISR gating, save to your profile |
| `camp_ops.sqf` | The 15 mainline operations: site finding, enemy spawns, objectives (clear, destroy, secure, rescue, HVT, hold), completion |
| `camp_flags.sqf` | What op unlocks do: partisan fireteam, forward supply point, supply helicopter, EW intercepts |
| `camp_rules.sqf` | Difficulty (Easy / Middle / Iron Man), saves only at the FOB or a safe house with caps, safe houses, wounds that carry over, Rest |
| `camp_board.sqf` | The FOB job board: 6-8 side jobs from what the enemy holds and does; main operations dig in while they wait |
| `camp_evidence.sqf` | Brass, blown doors, bodies, tire tracks; patrols read them, call them in, alert levels and quick reaction forces |
| `camp_civ.sqf` | Houses that hear you (dog, wake, look out, call, police, military); Safe City cameras (plates, faces); OPFOR camera view |
| `camp_ai.sqf` | Enemy personalities (veteran, regular, green, surrender, runner), the reload window, sleeping soldiers |
| `camp_doorgear.sqf` | Mirror, pole camera, thermal camera head: check the room through the door; the room may notice |
| `camp_hud.sqf` | Minimal Bodycam-style HUD and dark nights (client) |

**Inside Antistasi Ultimate:** use the `@long_haul` mod (`mod/README.md`); no mission editing. The FOB crate spawns at Antistasi's HQ, and you choose Main in game. The rest of this page is for Eden test missions.

## Setup (Eden)

1. Markers: `camp_main` (rear base, far from the fighting) and `camp_fob`. Optional: `camp_main_pad` for where deliveries spawn, and `camp_op1` … `camp_op15` to place an operation's site yourself.
2. Objects: crates named `camp_main_box` and `camp_fob_box`. If you leave them out, they're created at the markers. Without a `camp_main` marker, choose Main in game ("Establish Main (rear base) here", at least 4 km from the FOB).
3. `init.sqf`:
   ```sqf
   [] execVM "progression\prog_init.sqf";
   [] execVM "ai_cas\ai_cas_init.sqf";
   [] execVM "ai_cas\ai_cas_isr.sqf";
   [] execVM "campaign\camp_init.sqf";
   ```
4. Copy `cba_settings.sqf` to the mission root.

## How it plays

- **Main arsenal:** everything your Bivouac tiers allow.
- **FOB arsenal:** standard issue plus only what was hauled in.
- **Haul to FOB: <category> crate** (action on the Main box) spawns a crate holding your earned items in that category. Drive it, sling it or carry it into the FOB (within 150 m, stopped) and the FOB arsenal gets those items.
- **Request a vehicle** spawns an unlocked vehicle at Main. Park it at the FOB to add it to the FOB pool. FOB vehicles come back at the FOB when you restart.
- **Lost on the way:** the same crate or vehicle can't be requested again for 45 min (`rebuild_min`).
- **Dying:** hauled items you were carrying leave the FOB stock and have to be hauled again.
- **Operations board** (action on either box): map held, ops done / ready / locked, current CAS weapons and ISR tier.
- **Operations:** "Start operation: …" on either box shows the next three ops not done yet. The territory gate is checked when you start. One op runs at a time, and "Abort the current operation" cancels it.
  - The site comes from a `camp_opN` marker, else Antistasi's zone lists (nearest zone the rebels don't own), else the map: roads, transmitters, bridges, villages, towns, airfields.
  - Enemies spawn when you're within 1.5 km. They're Antistasi's occupant faction, else RHS VDV, else vanilla CSAT, and they get stronger with each op.
  - Objectives: **clear** the garrison (a few stragglers don't block it), **destroy** listed targets (ops 8 and 12 spread SAM / AA sites 0.6–4.5 km around the site, each with guards), **secure** an item (hold action), **rescue** captives ("Free and bring along", then walk them to the FOB), **HVT** (killed or cuffed), and **hold** the site against waves after it's clear.
  - Finishing all objectives completes the op: unlocks, CAS / ISR gating, save.
  - Testing shortcut: `["op2", true] call camp_fnc_completeOp;` skips the op entirely.
- **Unlocks:**
  - Vehicles.
  - AI CAS weapons: op1 none, op3 gun, op8 + LGB, op12 + bombs.
  - ISR tier: op1 Raven, op6 ScanEagle, op11 Shadow, op13 MQ-9.
  - Bivouac tier jumps.
  - **Flags:**
    - op5 **partisans**: FOB crate, "Request partisan fireteam" (4 fighters, 20 min cooldown).
    - op6 **forward supply**: drop a FOB-arsenal crate anywhere within 3 km of the FOB.
    - op9 **EW**: every 10 min, enemy groups within 3 km of the FOB are marked for 2 min.
    - op11 **supply helicopter**: "Haul by helicopter" at Main; if it's shot down, the crate is lost.
- **Territory held:** from Antistasi when it's running. Weighted: airfields 3, military bases 2, outposts / resources / factories / seaports 1; towns and roadblocks don't count. Otherwise set it by hand: `[25] call camp_fnc_setHeld;`. You get a hint when a zone change makes an op ready.
- **Side missions:** pay one Bivouac reward through `PROG_fnc_missionEnd` as before.
- **Save:** `CPL_CAMP_v1` in the host's profile. Reset: `profileNamespace setVariable ["CPL_CAMP_v1", nil]; saveProfileNamespace;`

## Campaign systems (design notes 19 Dec 2026)

Design: [docs/design/campaign-notes-2026-12-19.md](../../docs/design/campaign-notes-2026-12-19.md). Each file's header explains its rules and numbers; the numbers live in a config hashmap at the top (`camp_rulesCfg`, `camp_boardCfg`, `camp_evCfg`, `camp_civCfg`, `camp_aiCfg`, `camp_doorCfg`) so they're easy to tune.

- **Difficulty** is the CBA setting *Operation Long Haul > Difficulty*, read once when a new campaign starts and then kept with it.
- **Saving**: use *Save the game* at the FOB or a safe house (scroll menu). Antistasi's timed autosave is switched off; a save from Antistasi's own menu still works but counts against your saves.
- **Job board**: *Job board* at the FOB lists the jobs; *Take job N* starts one. One job or operation at a time.
- **Door gear**: face a closed door with a mirror or pole camera in your inventory, *Check the room*.
- **OPFOR / Zeus**: patrol reports, police dispatches, camera trips arrive as hints; Ctrl+Shift+C shows the last camera that tripped.
- **Checked against source (19 Dec)**: ACE `ace_medical_fnc_serializeState` / `deserializeState` / `fullHeal`, `ace_captives_fnc_setSurrendered`; Antistasi `A3A_fnc_saveLoop`, `autoSaveInterval`, the `A3A_event_serverGameSave` CBA event, `A3A_fnc_createUnit` with `loadouts_occ_police_*`, `vehiclesPolice`; cTab 1erGTD's helmet-cam list (`ItemcTabHCam`, `cTabHcams`) and UAV list (`allUnitsUav`).
- **Needs the game** (first-night job `11_campaign_systems`): the camera model class, the dog bark animation, the night aperture values, the mirror view position at real doors, AI grenade throws, and whether Breach - Rewrite's charges go through ACE's detonate event (if not, blown doors from its charges leave no evidence yet).

## Checked against Antistasi Ultimate's source (17 Dec 2026)

`sidesX`, `teamPlayer` (independent), `Occupants` (west, even with a Russian template), `Synd_HQ`, the zone lists (`airportsX`, `milbases`, `outposts`, `resourcesX`, `factories`, `seaports`, `controlsX`), `A3A_faction_occ` keys (`groupsSquad`, `vehiclesAPCs`, …), the `A3A_event_serverMarkerChange` CBA event, `serverInitDone`. Its `CfgRemoteExec` allows everything, so the remoteExec calls here work.

## Not done yet

- Op objectives are generic: clear, destroy, secure, rescue, HVT, hold. No scripted cutscenes or story beats.
- Main's spot on Chernarus 2020 is your call in game.

UNTESTED IN GAME. The first session is a test: check the `[CAMP]|…|INIT|` line in the RPT, then haul one crate and request one vehicle.

# Long Haul Campaign: Design Notes (voice session, 19 Dec 2026)

> **Status (19 Dec 2026):** built, not yet run in game. Where each part lives: `arma/campaign/README.md`, "Campaign systems". The pod and drone feeds with pod symbology: `arma/ai_cas/ai_cas_rover.sqf`. Mods for breaching, mortars, SOF gear and air defense: `docs/setup/mod-list.md`.

Goal: the campaign should feel real. Every decision should be one you'd make in real life, with no hero-shooter play and no AI you can predict.

## Difficulty modes
- **Iron Man:** one life. Damage is higher, gunshot wounds are much harder, ACE medical has to be done properly, and there are more enemies.
- **Middle:** one life per op. If you die, the op fails, the kit you carried is lost and the enemy gets stronger in that area. The campaign keeps going.
- **Easy:** respawns. Some kit is lost, but the penalty is light.

## Saves
- You can only save at the FOB or a safe house, never mid-fight.
- Each mode has a cap: a handful of saves on Easy, fewer on Middle.
- Iron Man saves only let you quit and resume. You can never rewind.

## Persistent wounds
- Injuries carry over between ops unless you rest at the FOB and skip a mission.

## Op structure
- Mainline ops never expire. Waiting only lets time pass, so the enemy digs in and the op gets harder.
- Side ops come from a board at the FOB with about 6 to 8 jobs, generated from what the enemy is doing (recon, convoy ambush, downed pilot rescue, radar strike, and so on). Missing one only costs loot, never story. The player should feel spoiled for choice, not stuck on a fixed line.
- Build the board out from the scenario generator already in the bridge repo.

## Mods: have / gaps
- **Have:** CBA, ACE3, RHS (US), cTab, BCE (optional, may be gone from the Workshop), Lordperal A-10, Drewski's replay mod, ACRE2 (replaces TFAR).
- **Missing:** no Arma DLCs. Firewill's pack was pulled. The full realism gear/weapon set hasn't been picked yet.
- **OPFOR:** RHS Russian (Shilka, Tunguska, ZU-23, Igla, tanks, BMPs) plus CUP. Long-range SAMs such as Pantsir and S-300 still need checking. The OPFOR air defense volume is listed in the index but missing from the project.
- **BLUFOR:** RHS US is the backbone. SOF gear (plates, NVGs, suppressed weapons) is still a gap.
- **Breaching:** True Breaching (door locking, shotgun/explosive/kick breaches) or a simpler Breaching Charge mod (needs ACE explosives). Red gets Semtex-type charges and blue gets C4, set through loadouts.
- **Mortars:** ACE (range tables, charges, wind) plus RHS tubes (Russian 82mm Podnos, US 81mm). Call for fire works by spotting, giving the grid and adjusting.
- **AI behavior:** LAMBS Danger as the base.

## Enemy AI
- Waiting for a machine gun to reload and then peeking needs a custom script. No known mod does it.
- Each AI soldier gets a personality rolled at spawn (veteran who waits you out, green guy who panics and sprays, one who surrenders, one who runs), so you can't learn a single pattern.
- Mirror use can be detected. Whether the enemy notices depends on his state (asleep or alert after hearing a stack-up), and he may react by shooting through the door, relocating or prepping a grenade.

## Door recon gear (based on real products)
- Starter: basic tactical mirror on a pole (Salient-style). It has a narrow view and can give you away.
- Unlock: under-door or pole camera (Zistos, EyeOn EyePole; Tactical Electronics CORE kit as the reference).
- End game: thermal camera head.

## Evidence system
- Player actions leave traces that last a while: brass (5.56 vs 7.62), blown doors, bodies, tire tracks.
- Patrols that find a trace read it ("5.56, not ours"), call it in, and the area goes on alert.

## Civilian / alert chain (inspired by Drewski's unreleased Russian-town system; our own version)
- Houses are mostly invisible "ears" running a simple decision tree with no AI inside. Inputs are player distance, noise (running, an unmuffled vehicle like a DPV), and time of day. The result is a roll for a call.
- Calls carry info ("loud engine heading north"), so police search the right area but don't have your exact spot.
- Each step in the chain takes time and can be broken: dog barks, neighbor wakes (~30 s), looks out, calls (1 to 2 min), a single police car checks, and the military arrives only if police find something.
- Leaving fast keeps it a non-event. Shooting the dog makes it worse.
- Cameras use the Russian Safe City model: plate readers and face recognition on main roads and junctions. A vehicle seen at 3 or more cameras gets flagged. Counters are back roads, swapping vehicles, or killing a camera, which itself raises suspicion.
- For a human OPFOR player: camera-trip alerts ("Camera 12, movement") with a live picture-in-picture view.

## cTab / feeds
- The AI pilot pod view is currently its own picture-in-picture window (Ctrl+T, Ctrl+Shift+T to resize). It **should move to cTab** as a ROVER-style feed, alongside the ISR drone feed.

## HUD
- The pod/tablet HUD has to be realistic. Charles can provide documentation.
- The player HUD is minimal, Bodycam-style. Arma's HUD is hidden. The ammo estimate appears only when you look down at the rifle (using ACE's mag check). Map and compass show only when you're holding them.

## Night (in progress, cut off)
- Nights should be realistically dark. Most nights you can't see anything from inside a house, which should feed into civilian detection odds.
# Bridge (Arma side)

`bridge_init.sqf` connects Arma to DCS through `bridge_x64.dll`. Design: `docs/design/bridge.md` §7.

**Server:** starts the extension, turns DCS weapon impacts and gun runs into Arma rounds, runs the optional shadow jet that Arma AA can lock, and sends the JTAC's laser, IR strobe, smoke and notices to DCS.
**Every client:** draws the smoothed proxy jet.

## Setup (Eden test mission)

1. Load `@bridge` (`bridge_x64.dll`) with BattlEye off.
2. Copy `config/transform.json` and `config/weapon_map.json` into `<mission>\bridge\`.
3. In `init.sqf`: `[] execVM "bridge\bridge_init.sqf";`, before any scenario script.

Settings are the `bridge_cfg` hashmap at the top of the file: ports, proxy and shadow classes, gun rate and spread, laser rate, strobe classes. Set `bridge_cfg` before the script runs to override them.

The laser code sent to DCS is the JTAC's ACE code, or ACE's default (1111) if the JTAC never changed it.

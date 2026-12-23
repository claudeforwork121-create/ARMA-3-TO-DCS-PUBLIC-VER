# DCS side (Lua)

| File | Goes in | What it does |
|---|---|---|
| `Scripts/ArmaBridgeExport.lua` | `Saved Games\DCS\Scripts\` (loaded from `Export.lua`) | Own-jet telemetry to Arma, about 30 Hz; chains any existing Export.lua |
| `bridge_ms.lua` | mission trigger: DO SCRIPT FILE | Weapons out (shot, position, impact, gun); laser, IR strobe, smoke, units and notices in |
| `Scripts/Hooks/ArmaBridge.lua` | `Saved Games\DCS\Scripts\Hooks\` | Network relay for when the mission can't use LuaSocket (the "hook" transport) |
| `ArmaBridge_OpsGraphics.lua` | mission trigger | F10 map marks for the kill box, IPs and TRPs |

`tests/test_lua.py` runs these against a stubbed DCS API, on Lua 5.1 (DCS's version) when lupa provides it:

```
cd tests && python3 -m unittest test_lua -v
```

Phase 0 Test 1 decides between the direct and hook transports (`phase0/README.md`).

**Two crew (AH-64D):** both seats can install `ArmaBridgeExport.lua`, each with `HOST` set to the Arma machine. The bridge lets the first seat it hears lead and holds back the other's position updates; the other seat's gun and TADS angles fill in when the leader's copy doesn't send them (for example, only the gunner's copy is calibrated). If the leader goes quiet for 2 s, the other seat takes over. The mission script runs only on the host.

**Setup check:** `tools\bridge_doctor.ps1` on this PC checks the install, the Export.lua line, the address it sends to, the export script's log (`Saved Games\DCS\Logs\ArmaBridgeExport.log`) and the firewall. Two houses: `docs/setup/two-houses.md`.

**Map and buildings:** `bridge_ms.lua` reports the loaded map to Arma every 30 s (Arma warns if it isn't `dcs_map`). It also sends DCS's own buildings near the aircraft to Arma, and places Arma's buildings in DCS where DCS has none (`static_types`: check the names in the Mission Editor).

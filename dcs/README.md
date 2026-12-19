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

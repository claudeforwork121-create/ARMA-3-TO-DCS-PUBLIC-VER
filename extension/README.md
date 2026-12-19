# Arma extension (bridge_x64.dll)

Built on `core/` with [arma-rs](https://github.com/BrettMayson/arma-rs). It runs a UDP thread for DCS and another for the voice service, and hands messages to SQF as extension callbacks.

| SQF call | |
|---|---|
| `"bridge" callExtension ["init", [<mission dir>, 49500, "127.0.0.1", 49501]]` | load `bridge\transform.json` and `weapon_map.json`, start listening for DCS |
| `"bridge" callExtension ["send", [<json>]]` | Arma → DCS (positions in Arma metres) |
| `"bridge" callExtension ["stats", []]` | `[received, bad, stale, forwarded, sent, send_errors, fallback_weapons]` |
| `"bridge" callExtension ["unmapped", []]` | DCS weapon names that used the fallback |
| `"bridge" callExtension ["cas_start", [49510, 49511]]` | link to the AI pilot's voice service (works without DCS) |
| `"bridge" callExtension ["cas_send", [<json>]]` / `["cas_stats", []]` | events to the voice service / counters |

Messages from each DCS script are sequence-checked separately (Export.lua and the mission script keep their own counters).

```
cargo test
cargo build --release      # Windows: target\release\bridge.dll -> <Arma 3>\@bridge\bridge_x64.dll
```

CI builds the Windows DLL on every push, and the release on `main`.

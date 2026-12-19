# bridge_core (Rust)

The library under the Arma extension. It builds and tests on any OS.

| Module | |
|---|---|
| `transform.rs` | DCS lat/lon ↔ Arma metres (UTM 38N plus the fitted affine transform) |
| `messages.rs` | Every message between the games: parsing, validation, conversion to SQF arrays and back to DCS. **The reference for message fields** |
| `weapon_map.rs` | DCS weapon name → Arma ammo, with prefix keys and a fallback |

`tests/cross_check.rs` checks the Rust transform against the Python one to within 1 mm. Its fixture comes from `tools/gen_fixtures.py`.

```
cargo test
```

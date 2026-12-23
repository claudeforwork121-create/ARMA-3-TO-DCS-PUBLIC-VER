# Operation Long Haul: DCS ↔ Arma 3 Bridge

[![CI](https://github.com/claudeforwork121-create/ARMA-3-TO-DCS-PUBLIC-VER/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/claudeforwork121-create/ARMA-3-TO-DCS-PUBLIC-VER/actions/workflows/ci.yml)

A DCS World pilot flies close air support for Arma 3 players in real time. The jet, its weapons, the JTAC's laser, IR strobes and smoke are shared between the two games, so a bomb dropped in DCS lands in Arma, and a laser lit in Arma guides it. When no human pilot is around, an AI pilot takes the 9-line by voice instead.

All of it runs inside a long co-op campaign built on Antistasi Ultimate.

> **Status:** built and tested outside the games. Nothing has run inside Arma 3 or DCS yet; that starts with the [first night](docs/first-boot.md). Details: [docs/status.md](docs/status.md).
>
> **Something broke?** [docs/failure-points.md](docs/failure-points.md) lists every failure point, the log line it leaves and the fix. Run `tools\bridge_bundle.ps1` on both PCs and send the zips. Every test runs for both the A-10C and the AH-64D: [docs/test-matrix.md](docs/test-matrix.md).

## What's here

| | |
|---|---|
| **The bridge** | Two-way UDP link between DCS and Arma: jet state, weapon release and impact, gun runs, laser, IR, smoke, ground units and notices, with a calibrated map transform |
| **AI CAS pilot and ISR drone** | Push-to-talk voice (Whisper → 9-line parser → pilot brain → Piper). It reads back, takes corrections, coaches mistakes, does talk-ons, and flies the attack in Arma |
| **Operation Long Haul** | A persistent campaign inside Antistasi Ultimate: rear base and FOB, logistics, 15 operations, unlocks, and a survivable ACE medical setup |
| **Training tools** | Generated CAS scenarios with answer keys, a randomised kill house, a progression system, and debriefs read from the game logs |
| **Install and checks** | A one-click Windows installer, Steam mod presets, and an in-game PASS / WARN / FAIL self-test |

## How it fits together

```mermaid
flowchart LR
    subgraph DCS["DCS World"]
        EX["Export.lua<br/>own-jet telemetry"]
        MS["bridge_ms.lua<br/>weapons · laser · IR · smoke"]
    end
    subgraph ARMA["Arma 3"]
        DLL["bridge_x64.dll<br/>(Rust)"]
        SQF["SQF: bridge · AI CAS ·<br/>campaign · scenarios"]
    end
    VOICE["Voice service<br/>Whisper · 9-line parser · Piper"]
    EX -- "UDP 49500" --> DLL
    MS <-- "UDP 49500 / 49501" --> DLL
    DLL <--> SQF
    VOICE <-- "UDP 49510 / 49511" --> DLL
```

Positions cross between the games through `config/transform.json`, fitted from landmarks measured in both ([docs/calibration.md](docs/calibration.md)).

## Getting started

New here? Read the [new player guide](docs/new-player-guide.md) first.

1. **Mods:** Arma 3 Launcher → Mods → Preset → Import `docs/Arma Preset - Shared.html` and `docs/Arma Preset - Client Only.html`.
2. **Install:** double-click `install/Install Long Haul.bat` ([install/README.md](install/README.md)).
3. **First night:** follow [docs/first-boot.md](docs/first-boot.md). It starts with the self-test.

The DCS pilot's part of the Phase 0 tests is a single page: [phase0/DCS-PILOT-GUIDE.md](phase0/DCS-PILOT-GUIDE.md).

## Documentation

Everything is indexed in [docs/README.md](docs/README.md): designs, setup guides, calibration, ops graphics and development.

## Development

```
cd tools && python3 -m unittest test_transform test_scenario_gen test_score test_replay test_killhouse test_progression test_cas_score
cd voice && python3 -m unittest discover tests
cd dcs/tests && python3 -m unittest test_lua
cd core && cargo test
cd extension && cargo test
```

Layout, builds and conventions: [docs/development.md](docs/development.md).

## Training material

`training/` holds the public part of the CAS / JTAC / CQB training set, built from public, approved-for-release sources ([training/README.md](training/README.md)).

## License

Free and open source under the [GNU General Public License v3.0](LICENSE). Anyone can use, study, change and share it. If you share a changed version, it has to stay open under the same license, so this stays available to everyone.

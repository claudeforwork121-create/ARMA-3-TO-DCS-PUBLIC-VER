# Playing from two houses (DCS at one, Arma at the other)

The bridge sends small UDP messages (well under 1 Mbit/s). What matters over the internet is delay and the odd lost packet, not bandwidth. A few streets apart is typically well under 50 ms, far inside what the bridge tolerates (it holds turret and laser data for 1 s, and carries the aircraft forward up to 1 s through a gap).

## 1. Connect the two PCs

Install **Tailscale** on both PCs and sign both into the same account (or share the device). Each PC gets a `100.x.y.z` address that works from anywhere, with no router ports to open. `tools\bridge_doctor.ps1` prints this PC's address.

## 2. Tell each side where the other is

| On | File | Set |
|---|---|---|
| DCS PC | `Saved Games\DCS\Scripts\ArmaBridgeExport.lua` | `HOST` = the **Arma PC's** Tailscale address (both seats' PCs, if two crew) |
| DCS PC | `bridge_ms.lua` (in the mission) | `B.cfg.host` = the **Arma PC's** Tailscale address |
| Arma PC | `bridge_cfg` in `bridge_init.sqf` | `dcs_host` = the **DCS PC's** Tailscale address (the one running the mission) |

## 3. Firewall

Run `tools\bridge_doctor.ps1 -Fix` as administrator on each PC: it adds UDP 49500 in on the Arma PC and UDP 49501 in on the DCS PC.

## 4. Wire both PCs if you can

Wi-Fi is fast on average but stalls for a fraction of a second now and then (microwaves, other people streaming). UDP doesn't resend: a lost update is just gone. An ethernet cable on both ends is the biggest single improvement. The Arma log reports the link every 30 s (`NET`: updates, largest gap, gaps over 0.25 s), and players get a message if it's choppy.

## 5. What you see when something's wrong

- Arma, after 60 s: a chat line naming the missing piece (no DCS at all / no mission script / no aircraft data).
- Arma: `DCS link lost (or DCS paused)` / `DCS link back`. The aircraft is held where it was last seen.
- DCS: `ARMA LINK UP`, `ARMA LINK LOST`, `ARMA LINK BACK` on screen.
- Either PC: `tools\bridge_doctor.ps1`.

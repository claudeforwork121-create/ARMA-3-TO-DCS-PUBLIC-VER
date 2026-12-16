# ACRE2 setup for the solo JTAC

Written 15 Dec 2026, when you decided to switch from TFAR to ACRE2. Anything marked **CHECK** needs confirming in game; ACRE2's keybinds and menus have changed between versions.

## 1. Why ACRE2

ACRE2 models radio signal properly: terrain blocks it, distance and antenna matter, and each radio has its real interface, channels and power settings. TFAR is simpler. For a realism-first group, ACRE2 is the standard.

**Nothing in the bridge code uses TFAR**, so the switch only affects the training docs and your mod list.

## 2. What everyone needs

1. The **ACRE2** mod (Workshop 751965892) and **CBA_A3**. Remove TFAR from the preset: running both causes conflicts.
2. **TeamSpeak 3.** ACRE2 carries in-game voice over TeamSpeak, the same as TFAR did. Everyone joins the same TeamSpeak server before launching Arma.
3. **The ACRE2 TeamSpeak plugin.** On first launch with ACRE2 loaded, Arma copies the plugin into TeamSpeak. If TeamSpeak is running as a different user or installed in an unusual place, it can fail. **CHECK** in TeamSpeak: Tools > Options > Addons, and confirm "ACRE2" is listed and enabled.
4. Same mod version for everyone, including the server.

## 3. The three nets you run

| Net | ACRE2 radio | Who | Use |
|---|---|---|---|
| **Ground** | AN/PRC-343 (short range, squad) | You and your second troop | Movement, security |
| **Fires** (if mortars or artillery are scripted) | AN/PRC-152 (handheld) or AN/PRC-117F (manpack) on its own channel | You | Call for fire |
| **Air (TAD)** | **Discord**, not ACRE2 | You and the DCS pilot | 9-lines, talk-ons, clearance. The pilot is in DCS and can't hear ACRE2 |

**Realism house rule** (carried over from the TFAR version): you can only talk to the pilot on Discord while you're carrying a powered-on PRC-117F or PRC-152 in game. Radio destroyed or pack dropped means you're NORDO to the aircraft.

## 4. Keys and radio controls

- ACRE2's keys live under **Options > Controls > Configure Addons > ACRE2** (CBA keybinds). **CHECK** the defaults on your version and write them here: transmit on the active radio, transmit on radios 2 and 3, and cycle the active radio.
- **Put Discord push-to-talk on a different key** from every ACRE2 transmit key, so a 9-line never goes into the game world and a ground call never goes to the pilot.
- Open a radio's own interface through ACE self-interaction (Equipment > Radios) or ACRE2's "open radio" key. The PRC-152 and PRC-117F have their real keypads and displays, so set channels the way the real radio does.
- ACRE2 lets you put each radio in the **left ear, right ear or both**. Put the ground net in one ear and fires in the other.

## 5. Pre-mission radio check

- [ ] TeamSpeak running, ACRE2 plugin enabled, everyone on the same TeamSpeak server
- [ ] No TFAR in the loaded mods
- [ ] Ground net: PRC-343 on the same channel as your second troop; radio check both ways
- [ ] Fires net: PRC-152 or PRC-117F channel set; radio check with whoever runs the scripted guns (if any)
- [ ] Discord TAD push-to-talk tested with the pilot, on a key no ACRE2 transmit uses
- [ ] Earpieces set: ground in one ear, fires in the other

## 6. Docs updated for the switch

TFAR was replaced with ACRE2 in Volume 8 (Solo JTAC SOP), Volume 7 (Ground Combat and CQB) and Kneeboard Cards Set 2's comms card. Older chat logs still say TFAR and are left as they were.

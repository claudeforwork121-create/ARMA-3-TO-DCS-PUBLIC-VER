# Campaign Design: Antistasi-Style Long Campaign

Version 0.1, 16 Dec 2026. Written 17 Dec 2026 (`arma/campaign/`: core, 15 operations, flags; `mod/` for Antistasi), not yet run in game. Working name: **Operation Long Haul** (rename it whenever you like).

## 1. What it is

A campaign of 100+ hours for the solo JTAC (and your buddy on DCS nights), built as an **extension mod for Antistasi Ultimate**, so their system runs underneath without being forked.

- **Map:** Chernarus 2020 (CUP Terrains Maps 2.0, already in the mod list, no DLC).
- **Sides:** US SOF (RHS USAF) against an occupying Russian force (RHS AFRF).
- **Later:** a full Caucasus map grown out of the Gori box, so the DCS bridge works across the whole campaign. Until then, DCS sessions run on the Gori box.

Related designs: `docs/design/ai-cas-pilot.md` (AI pilot and ISR ladder) and `arma/progression/README.md` (Bivouac tiers).

## 2. What Antistasi provides and what the extension changes

| System | Antistasi Ultimate (kept) | Extension (changes or adds) |
|---|---|---|
| Territory | Towns, outposts, bases, airfields, war level | Mainline operations gated on territory share |
| Enemy response | QRFs, patrols, air patrols, artillery, rising war level | Russian EW (Crows) and air defense use the OPFOR volume |
| Side missions | Logistics, rescue, assassination, convoy, destroy | Each pays one Bivouac reward by objective type |
| Arsenal | Collect-to-unlock | **Replaced** by Bivouac tiers, kept at the rear base (section 4) |
| HQ | Movable HQ | Becomes the **FOB** (section 4) |
| Air support | Built-in dive bombers | **Replaced** by the AI CAS pilot and ISR ladder |
| Medical | Any | ACE + KAT with tuned survivability (section 3) |

Antistasi's rule is to load each modset whole and not mix variants. Your mod list loads RHS and CUP together. **VERIFY** in the first session that the RHS templates come up cleanly with CUP loaded.

## 3. Survivability: not paper

Goal: a 9 mm round to the hand is a hit to treat, not a death. Deaths should come from real hits to the head and torso, bleeding out untreated, or massed fire. Armor tiers should matter.

ACE settings (CBA `cba_settings.sqf`, server-forced). **Starting values, tune them in Phase 0:**

| Setting | Value | Effect |
|---|---|---|
| `ace_medical_fatalDamageSource` | 0, large hits to vital organs only | Limb hits never kill outright |
| `ace_medical_playerDamageThreshold` | about 3.0 (default 1.0) | Takes several solid torso hits before a fatal one |
| `ace_medical_AIDamageThreshold` | 1.0 | Enemies stay normal |
| `ace_medical_statemachine_fatalInjuriesPlayer` | in cardiac arrest only | A fatal hit puts you into cardiac arrest, not straight to death |
| `ace_medical_statemachine_cardiacArrestTime` | 300 s | Time for your AI teammates or a buddy to work on you |
| `ace_medical_bleedingCoefficient` | 0.75 | Bleeding stays dangerous but slower |
| `ace_medical_spontaneousWakeUpChance` | 0.15 | Some chance to come back from unconsciousness on your own |
| `ace_medical_limping` / fractures | on | A hand or leg hit still hurts your aim and movement |

- **Armor matters:** Bivouac armor tiers (IOTV → SPCS → JPC/AVS) map onto ACE's real armor values. Better plates means surviving hits that would drop you in tier 0 kit.
- **KAT** adds airway and breathing problems. Head and chest hits are the dangerous ones, as they should be.
- **When you do die:** you respawn at the FOB and lose the kit you had on you. Anything above tier 0 you lose has to come back from the rear base by logistics run (section 4). That makes death costly without ending the campaign.

The setting names and values were checked against the ACE3 source on 2026-12-19 (`docs/status.md`). If a later ACE version renames one, CBA ignores it silently, so compare with Addon Options after big ACE updates.

## 4. Rear base and FOB

### 4.1 Rear base ("Main")

- A fixed, secure base placed far from the fighting, in a remote corner of Chernarus. The spot gets picked in game, at least 8–10 km from any enemy airfield or base. **VERIFY**
- It holds **everything you've unlocked**: the full Bivouac arsenal at your current tiers, the vehicle pool, aircraft, drones and heavy weapons.
- Enemies never attack it (out of bounds for Antistasi's attacks), but the road and air routes out of it are not safe.

### 4.2 FOB (Antistasi's HQ, where you operate)

- This is where you spawn, plan and launch missions.
- **Arsenal:** tier 0 standard issue is always there, unlimited. Anything higher is only there if it was **hauled in**.
- **Vehicles:** only what's been delivered.
- The FOB can be attacked and moved, following Antistasi's HQ rules. If it's overrun, everything stored there is lost.

### 4.3 Logistics runs

To get a mounted .50 technical, a Little Bird or a crate of tier 3 kit to the FOB, you go and get it.

- **At Main, request** an unlocked item. It spawns at the motor pool, the pad or as a crate.
- **Move it:**
  - Ground: drive it, or carry crates in a truck with ACE cargo.
  - Air: sling-load it or fly it.
- **Deliver it** inside the FOB perimeter, and it's registered to the FOB:
  - Crates fill the FOB arsenal (each crate holds a set number of items per category).
  - Vehicles join the FOB vehicle pool.
- **Risk:**
  - Routes run past enemy patrols, and attention rises with the war level.
  - Air movement can draw enemy air patrols and MANPADS.
  - Anything destroyed on the way is gone, and Main needs a rebuild timer (hours in game) before it can be requested again.
- **Shortcuts you can earn:** mainline operations unlock supply helicopter runs (AI-flown deliveries with a chance of being shot down) and a forward supply point that halves the drive.

Logistics should take about 15–25% of play time. It's the main thing slowing you down, and it gives quieter sessions a purpose.

## 5. Progression

### 5.1 Side missions (many)

Each one pays **one** Bivouac reward based on the objective type (the tables in `arma/progression/README.md`): a tier step in one category, an MQ-9 part or an aviator special. Antistasi's own side missions and the existing scenario/kill house missions all count.

### 5.2 Mainline operations (big unlocks)

Each one is gated on how much of the map you hold and your current war level. Each is a multi-phase operation lasting 2–4 hours.

| # | Operation | Gate | Unlocks |
|---|---|---|---|
| 1 | Establish the FOB | start | FOB, Main, logistics runs, RQ-11 Raven |
| 2 | Cut the coastal road | 5% held | Mounted .50 technical, M1151 |
| 3 | Seize the radio relay | 10% | AI CAS pilot (guns and rockets), ACRE2 long-range set |
| 4 | Raid the supply depot | 15% | Tier jump: rifles and optics +1 |
| 5 | Free the partisans | 20% | Local militia squads you can recruit |
| 6 | Hold the river crossing | 25% | ScanEagle, forward supply point |
| 7 | Take the small airfield | 30% | AH-6/MH-6 Little Bird, aviator kit |
| 8 | Hunt the SAM network | 35% | AI CAS: GBU-12 and laser deliveries |
| 9 | Seize the EW site | 45% | Crows EW kit for your side, jammers |
| 10 | Armored push | 55% | Stryker / MRAP, Javelin (if not already earned) |
| 11 | Take the main airbase | 65% | RQ-7 Shadow, MH-60, supply helicopter runs |
| 12 | Break the air defense belt | 75% | AI CAS: full loadout, two-ship |
| 13 | Build the MQ-9 (needs all 5 parts) | 80% | MQ-9 with FLIR and laser |
| 14 | Decapitation | 90% | Final tier caps: IVAS, .300 BLK and the like |
| 15 | Final assault on the Russian command | 100% path | Campaign win |

### 5.3 Pacing to 100+ hours

| Stage | Hours | Feel |
|---|---|---|
| Ops 1–4 | 0–20 | Tier 0–1 kit, small raids, Raven only, a lot of walking |
| Ops 5–8 | 20–50 | Partisans, first air support, a war level that bites back |
| Ops 9–12 | 50–85 | Vehicles and helicopters, a full EW and air defense fight |
| Ops 13–15 | 85–110+ | Top kit, MQ-9, the endgame |

Antistasi's own war-level pressure (counterattacks on held towns and the FOB) keeps territory from being a one-way ratchet, which is most of what keeps the length honest.

## 6. Air support and DCS nights

- **Solo nights:** the AI CAS pilot, at whatever capability the mainline operations have unlocked. Called through the voice service.
- **Buddy nights:** your buddy can fly CAS from DCS only on the Gori box for now. On the Chernarus campaign he can take the AI CAS role in Arma, a Little Bird once you've earned it, or the ISR drone. Once the Caucasus map exists, he flies DCS in the campaign too.

## 7. Replay and AAR

**Drewski Replay Mod** ([GitHub](https://github.com/businessdrewski-hash/Drewski-Replay-Mod), viewer on Steam Workshop 3850818884).

- **Record:** run `Drewski Replay Tools.exe` → **Mission recorder** → pick the mission's `mission.sqm` → **Install recorder** (Eden test) or **Install and export PBO** (server). It adds `[] execVM "bellum\init.sqf";` to `init.sqf`, next to this project's lines; no addon is needed to record. Recording starts on its own; keep RPT logging on.
- **Watch:** **Replay converter** → the host's RPT → one replay PBO per round → put it in `<Arma 3>\Missions`, enable Drewski Replay Mod plus the session's mods, **Singleplayer > Scenarios**, **Tab** for controls.
- **Debrief:** the same RPT feeds `tools/score.py`, `tools/cas_score.py` and `tools/killhouse_score.py`. Their `[SCN]`, `[CAS]`, `[KH]` lines and the recorder's `BELLUM_*` lines share the file without clashing.
- **VERIFY:** Antistasi Ultimate missions ship packed. The recorder needs an editable `mission.sqm`, so either unpack the Antistasi mission into an Eden folder first or check whether the toolkit's PBO option handles it. Also check the scripted AI CAS run (position set every frame) plays back smoothly.

## 8. Build order

1. `cba_settings.sqf` with the survivability values, then test getting shot on purpose.
2. Extension skeleton loading next to Antistasi Ultimate on Chernarus 2020 (RHS USAF against RHS AFRF).
3. Bivouac arsenal replacing Antistasi's arsenal, split between Main and the FOB.
4. Logistics: request, spawn, deliver, register, rebuild timers.
5. Side mission reward hook.
6. Mainline operations 1–4, then the rest in batches.
7. AI CAS and ISR as supports (once that build reaches the Arma side).
8. Replay mod: Drewski Replay Mod (section 7).

## 9. Things to check in Phase 0

- RHS and CUP loaded together under Antistasi Ultimate.
- ACE medical setting names and how the values feel.
- A spot for Main on Chernarus 2020, and the travel times to likely FOB sites.
- Antistasi's extension hooks for the arsenal, HQ and supports.
- Save size and load time after a long campaign (Antistasi saves to your profile).

> **Newer design notes (19 Dec 2026):** [campaign-notes-2026-12-19.md](campaign-notes-2026-12-19.md): difficulty modes, saves, persistent wounds, op board, enemy AI personalities, evidence and civilian alert chain, cameras, cTab feeds, minimal HUD, dark nights. Not built yet.

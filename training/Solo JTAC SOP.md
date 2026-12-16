# Solo JTAC SOP

*Volume 8 of the Arma 3 fires set. The full procedure for one person on the ground in Arma 3 (ACE3, ACRE2; switched from TFAR 15 Dec 2026) controlling one A-10 flown in DCS through the bridge. Written 12 Dec 2026.*

**Nothing here is simplified.** You run the full JP 3-09.3 sequence (JTAC Handbook §7) with no TACP, no JFO and no ops center. This SOP shows how one person fits it all in. Doctrine references point to Volumes 1–3; the one-man arrangement itself is **Analysis**.

**Who plays what:**

| Real role | In your games |
|---|---|
| JTAC, JFO, TACP, ground commander, security | **You** |
| ASOC / air request approval | Pre-approved: the mission briefing counts as the approved request (house rule) |
| Weapons release authority | Delegated to you by the briefing (house rule) |
| Aircraft | Your buddy in the A-10 (DCS) |
| Second troop (rare) | Security and gunner first, JFO second (§9) |

---

## 1. Communications plan

The pilot is in DCS, so he can't hear ACRE2. Voice between you runs on **Discord** (decided 12 Dec 2026).

| Net | Medium | Who | Use |
|---|---|---|---|
| **TAD** (JTAC ↔ aircraft) | **Discord voice channel**, push-to-talk on its own key | You, pilot | Terminal attack control **only**. Brevity only |
| **Ground** | ACRE2 AN/PRC-343 | You, second troop | Movement, security |
| **Fires** (if mortars or artillery are scripted) | ACRE2 AN/PRC-152 or PRC-117F, separate channel | You | Call for fire to the scripted battery |
| **Guard** | Agreed code word on the Discord channel ("GUARD, GUARD") | Either | Emergencies: shot down, JTAC down, abort-everything |

**Discord setup:**
- One voice channel just for TAD (e.g. `#tad`). Nobody else joins it during a mission.
- **Push-to-talk only**, no voice activity, so game noise and ground chatter don't key the net.
- Turn off Discord's noise suppression if it clips radio-style short calls; test a full 9-line once.
- ACRE2 still needs **TeamSpeak** (with the ACRE2 plugin) for in-game radio voice with your second troop. When he's there you run both: TeamSpeak/ACRE2 for ground, Discord for the pilot. Solo, TeamSpeak is optional. Setup: `docs/ACRE2 Setup for the JTAC.md`.

**Rules:**
- **Put Discord TAD on a different push-to-talk key** from every ACRE2 transmit key so you never send a 9-line into the game world or a ground call to the pilot.
- **Realism option (house rule):** only transmit on TAD while you have an ACRE2 PRC-117F or PRC-152 on you and switched on. If the radio's destroyed or you've dropped your pack, you're NORDO to the aircraft.
- **Loss of comms:** the pilot holds at the last holding point until **bingo** or until you come back. No attacks without clearance. Ever.
- **Abort code / authentication:** agree a two-letter challenge-and-reply set before each mission and write it on your kneeboard.

---

## 2. Before the mission

### 2.1 Planning (30–45 min, at the desk)
1. **Read the mission card** from the scenario generator: task, area, threat level, time.
2. **Terrain study:** map recon of the target area, likely enemy positions, **two OPs and one fallback**, routes in and out (Volume 7 §2–4).
3. **Ops graphics:** pick the holding point, initial points and target reference points from the Gori ops graphics. Send them to the pilot before he takes off.
4. **Fire support plan:** which weapons you expect to use where; **danger-close distances** for each (Volume 1 §1.1); your own position relative to each target.
5. **Threat plan:** expected enemy air defense (OPFOR Volume §6). Decide the attack altitude block and the run-in directions that avoid it.
6. **Pre-write** what you can: situation update (TEFACHR), pre-filled 9-lines for planned targets (lines 1–3, 9), restrictions, and the laser code.

### 2.2 Load-out (*Analysis*, adjust to your mod set)
- LR backpack radio (TAD, see §1) and SR radio.
- Laser designator with spare batteries, rangefinder, binoculars.
- Map, compass, GPS / cTab tablet.
- **Marks:** IR strobe, IR grenade or chemlights, smoke (at least 2 colours), VS-17 panel if your mods have one.
- Rifle, **6–8 magazines**, 2 frags, 2 smoke for yourself.
- ACE medical: bandages, 2–4 tourniquets, morphine, saline if your settings use it.
- Water. Keep the total load low enough to sprint (Volume 7 §3.2).

### 2.3 Pre-combat checks (before stepping off)
- [ ] Discord TAD push-to-talk tested with the pilot; ACRE2 keys tested if your second troop is on.
- [ ] Laser code set on the designator and briefed to the pilot.
- [ ] Own start grid, OP grids and fallback grid on the kneeboard.
- [ ] Abort code and authentication table.
- [ ] Danger-close table for the loaded weapons.
- [ ] Pilot has: holding point, IPs, TRPs, threat picture, your call sign.

---

## 3. Infiltration and OP occupation
Follow Volume 7 §4. Air-related additions:
- **Pilot holds** at the holding point, high and outside the threat rings, until you're set. Don't pull him in early just because he's bored.
- On the way, send short **position updates** ("JTAC at checkpoint 2").
- Once in the OP: designator set up, **own grid confirmed**, target area observed **at least 5 minutes** before calling him in. You need a picture before you brief.

---

## 4. The one-man control cycle

This is JTAC Handbook §7, re-ordered so one person never has to do two things at once.

| Step | You | Time budget |
|---|---|---|
| 0 | **Security scan** of your surroundings; check nothing's moving toward you | 30 s, **repeated before every step marked ⚠** |
| 1 | **Check-in** from the pilot: mission number, ordnance, playtime, abort code | — |
| 2 | **Situation update** (TEFACHR) from your pre-written card | 1 min |
| 3 | **Game plan**: type of control, method of attack, effect/ordnance, interval | 30 s |
| 4 | ⚠ **9-line**, remarks, restrictions | 1–2 min |
| 5 | **Readbacks**: lines 4, 6 and restrictions. **Check them against your card** | 30 s |
| 6 | **Correlation**: talk-on, or confirm the pilot's sensor picture | 1–5 min |
| 7 | ⚠ **Mark** 30–45 s before TOT (laser, IR or smoke) | — |
| 8 | **IN call** → check the jet's heading against the final attack heading, check **your own position and any friendlies** → **CLEARED HOT** or **ABORT** | 10 s |
| 9 | **Assess**: watch impacts, correct ("from lead's hits…") | — |
| 10 | ⚠ **BDA** (SALT-R), re-attack decision, log it | 1 min |
| 11 | **Relocate** if the attack may have revealed you | — |

**Workload rules:**
- **Never brief while moving.** Stop, get into cover, then talk.
- **The jet waits, you don't.** If you're under threat, tell the pilot "**HAWG, hold, JTAC busy**" and deal with it. He stays at the holding point.
- **Write as you go.** Line 4 and 6 numbers come from your card, not your memory.
- **One attack at a time.** No stacking multiple targets unless you've practised it (Training Ladder L7).
- **Pause before CLEARED HOT.** Say the target, the friendlies and the run-in to yourself. This is where real fratricide happens.

---

## 5. Choosing the type of control when you're alone

| Situation | Control | Why |
|---|---|---|
| You can see the target **and** the jet at release | **Type 1** | Best safety. Watch his nose and the geometry |
| You can see the target but **not** the jet (he's high, behind a ridge, at night), or the bomb is released on coordinates | **Type 2** | You still clear each attack; check the IN call's heading against the run-in you gave |
| Multiple targets in an area, no friendlies near, jet has its own sensor picture | **Type 3** | "CLEARED TO ENGAGE" inside set limits. Frees you for security and navigation |
| **You're in contact** and need time | **Type 3** if the targets are well away from you; otherwise **hold the jet** | Don't run Type 1 while you're shooting |

Volume 1 §7: once the 9-line is out, don't switch from Type 1 to Type 2/3 mid-attack. Re-brief instead.

---

## 6. Marking alone

- **Laser:** keep the laser on from "**LASER ON**" until the bomb hits. You can't move or fight while lasing; get into a secure position first. Check the laser-target line and the final attack heading (FAH outside ±10° and inside ±45° of the LTL, Volume 1 §4).
- **IR pointer at night:** "SPARKLE" on the target; the pilot calls "**SNAKE**" if he can't pick it up: oscillate the pointer in a figure eight about the target (ATP 1-02.1, 2025). Only works if the bridge shows IR to the pilot (Phase 0 Test 3).
- **Smoke:** you have to be close to throw it. Usually a 40 mm smoke round or a scripted mark. Correct from the smoke ("from the mark, 200 north").
- **Marking yourself** (friendly position): IR strobe or a smoke colour you've briefed. Only when the pilot needs it; it also tells the enemy. **[13 Dec]** ATP 3-04.1 (public release, 2016) lists the means Army ground units use to mark friendlies: VS-17 panels, MRE heaters, IR strobes, IR chemical lights and glint tape, and says the choice depends on terrain, foliage and where the aircraft are relative to you. Brief which one you're using.

---

## 7. Contingencies

| Event | Action |
|---|---|
| **You're found during the cycle** | "HAWG, **ABORT**" if an attack's running. Then Volume 7 §6.1–6.2. Re-brief from the fallback OP |
| **Troops in contact (you)** | Break contact first. If you can't: **danger close** CAS on the enemy (§8) |
| **Laser fails** | Switch to coordinate attack (Type 2) or a talk-on with smoke. Tell the pilot "**LASER DOWN**" |
| **Radio fails** | Pilot follows loss-of-comms (§1). Fix or swap radio; re-establish with authentication |
| **Jet hit / ejects** | Pilot calls on Guard. You note the position, report it, and decide whether you can reach him (CSAR is a bonus scenario) |
| **Wrong target hit** | Stop all attacks. Log it. Debrief it as a U unless the pilot was cleared on that target |
| **Weather / visibility change** | Re-check Type 1 feasibility. Shift to Type 2 or hold |
| **Abort needed** | "ABORT, ABORT, ABORT" three times on TAD; the pilot acknowledges with the abort code |

---

## 8. Danger close on yourself

Sometimes the only fire support that can save you is the jet, and you're inside its danger-close distance.

1. Tell the pilot "**TROOPS IN CONTACT**" and your **exact grid**.
2. Pick the **smallest effective weapon** (30 mm gun first, Volume 1 §1.1).
3. **Run-in parallel** to your position, not over your head, so a short or long release doesn't land on you.
4. Line 6 remarks: "**DANGER CLOSE**, friendlies [distance] [direction] from target." The pilot must read back "danger close".
5. As the commander, you accept the risk by giving your initials ("DANGER CLOSE, initials CL" or your callsign letters). **[13 Dec]** ATP 3-04.1 defines "danger close" as ordnance inside the 0.1 percent probability-of-incapacitation distance, which means you are accepting about a 1 in 1,000 chance of a friendly casualty. It says to state "cleared danger close" in line 5 of the call and pass the initials, and that this clearance may be preplanned. Adding "at my command" makes the aircraft call "ready to fire" and wait for you.
6. **Get into the best cover you've got** and keep your head down at impact.

**[13 Dec] Helicopter variant: the 5-Line.** When the aircraft is an Army attack helicopter (Apache), ATP 3-04.1 says to use the friendly-centric 5-Line, which does not need a JTAC: (1) observer and warning order ("[aircraft], this is [you], fire mission, over"); (2) friendly location and mark; (3) target location (bearing and range, TRP, grid); (4) target description and mark; (5) remarks (threats, danger close, restrictions, at my command). If the airspace between the aircraft and target is clear, sending it is clearance to fire unless line 5 says "danger close" or "at my command". New teams give a **check-in brief** first (aircraft, team, munitions, night vision, station time). Before attacking, the crew works out its technique, pattern, munitions and ranges (TPM-R). The 9-line in §4 stays the fixed-wing format.

---

## 9. When there are two of you

- **Second troop = security and gunner first.** He watches your back while you work the cycle.
- **JFO second.** If he can see the target, he can lase it while you control: brief the pilot on **who's lasing** and from where (LTL changes).
- **You keep control** (one voice on TAD). He doesn't talk to the pilot unless you're down.
- **If you're hit:** he calls "**JTAC DOWN**" on Guard; the pilot holds. Whether he can take over control depends on what he's qualified for on the Training Ladder.

---

## 10. Exfil and debrief
- Relocate before exfil if you've been lasing from one spot.
- Pilot RTBs or holds for re-tasking. Send a final **BDA summary**.
- **Debrief within an hour** with the scoring tool's output (Hit Scoring tool): every attack, every abort, every time you were found.

---

## 11. Kneeboard checklist

**Before step-off:** Discord TAD key · laser code · OP + fallback grids · abort code + authentication · danger-close table · pilot has holding point / IPs / TRPs / threats.

**Control cycle:** Scan ⚠ · Check-in · TEFACHR · Game plan · Scan ⚠ · 9-line + remarks + restrictions · Readback (4, 6, restrictions) · Correlate · Scan ⚠ · Mark · IN → geometry + friendlies → **CLEARED HOT / ABORT** · Assess · BDA · Relocate?

**Contact:** "HAWG hold, JTAC busy" → cover → return fire → break contact → fallback OP → re-brief.

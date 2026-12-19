# Night and IR Operations

*Volume 10 of the Arma 3 fires set. Night CAS, IR marking, NVGs and night ground movement for one JTAC in Arma 3 (ACE3) with one A-10 in DCS through the bridge. Written 12 Dec 2026.*

Doctrine comes from the volumes already in your folder: JFIRE IR brevity (Volume 2 §7.2), the IR pointer warnings (Volume 1 §3.6), and JP 3-09.3's night planning questions (Volume 3 §13). **The bridge and Arma/ACE notes are Analysis**: they depend on the Phase 0 tests and need checking when your PC is back.

---

## Contents
1. Why night changes everything
2. The light: moon, illumination and what it does
3. NVGs: what you can and can't see
4. Your IR kit
5. IR brevity (the words)
6. Marking the target at night
7. Marking yourself at night
8. IR safety and fratricide
9. Night control: type, timing and geometry
10. Moving and fighting at night on the ground
11. What the bridge has to carry (build list)
12. Night pre-mission checklist
13. Night drills (graded)
14. Sources

---

## 1. Why night changes everything (*Analysis*)

- **The pilot sees less.** Through NVGs his field of view is narrow and his depth perception is poor. Talk-ons that work by day ("the brown building") don't work at night.
- **You see less.** Your NVGs narrow your view too, and you'll miss threats on your flanks.
- **IR changes the game.** Your IR pointer lets you show the pilot the target directly. But anyone with NVGs, including the enemy, can see your beam and trace it back to you.
- **Errors are more dangerous.** Without good visual cues, the risk of a wrong target or fratricide goes up. Volume 1 §3.6: **never use an IR pointer as the only mark or the only way to verify the target.**

---

## 2. The light

The second JP 3-09.3 night question is about light at TOT: moon phase, rise, set and angle, overall illumination, dusk or dawn, city lights, and whether anyone's actions will change the light.

| Condition | Effect |
|---|---|
| **High illumination** (moon high, more than half full) | NVGs work very well. You and the jet are easier to see. IR beams are harder to see against a bright background |
| **Low illumination** (no moon, or moon down) | NVGs get grainy. IR beams stand out clearly. Terrain features are hard to pick out |
| **Moon low on the horizon** | Long shadows; looking toward the moon washes NVGs out. Pick run-ins and your OP so neither of you looks into it |
| **City lights** (Gori) | Wash NVGs out near them. Volume 2: in urban areas at night, aircraft fly 1,500–3,000 ft AGL so city lighting doesn't silhouette them from below |
| **Fires, flares, explosions** | Bloom NVGs for a moment. Your own bombs will do it. Plan to re-acquire after each hit |

**In Arma and DCS (*Analysis*):** both sims set the moon from the mission date and time. The scenario generator should keep **DCS and Arma on the same date and time** so the moon matches (bridge build list, §11). Check the moon phase for the date you pick before each night event.

---

## 3. NVGs: what you can and can't see (*Analysis*)

**You (Arma, ACE3):**
- ACE3 adds NVG effects (grain, reduced brightness, limited depth). Learn your NVG model's look in the editor.
- You can see IR pointers, IR strobes, IR chemlights and IR grenades through NVGs. Without NVGs you see none of them.
- AI with NVGs see IR too. Assume OPFOR has some NVGs unless the generator says otherwise.

**Pilot (DCS A-10C):**
- He sees the DCS world, not Arma. Everything IR he sees must be **created in DCS by the bridge** (§11). If the bridge doesn't send it, he doesn't see it.
- His NVG view is narrow. He'll find the IR mark faster if you tell him **where to look** first (from a TRP or the holding point direction).

---

## 4. Your IR kit (*Analysis*, check the class names in your mod set)

| Item | Use | Arma/ACE notes |
|---|---|---|
| **IR laser pointer** (rifle attachment) | SPARKLE on the target; aiming | Vanilla IR pointer attachment, visible on NVGs. Toggle on/off with the light/laser key |
| **IR strobe** | Mark your own position | ACE3 has an IR strobe item; attach it or place it on the ground |
| **IR chemlights** | Mark positions, routes, cleared rooms | ACE3 IR chemlight; visible on NVGs only |
| **IR grenade** | Mark a target or a position by throwing | Vanilla IR grenades (both factions); flashes on NVGs |
| **Laser designator** | Guide bombs; mark for the jet's spot tracker | Works day and night; not visible on NVGs in vanilla (check your mod) |
| **Thermal sight** (if allowed) | Find targets | Makes you much better than the AI at night; decide whether it's allowed |
| **IR illumination rounds** | Light up an area for NVGs only | If your mortars are scripted (Volume 2 tables have them) |

---

## 5. IR brevity (the words)

From JFIRE (Volume 2 §7.2):

| Word | Meaning |
|---|---|
| **SPARKLE** | Mark the target with an IR pointer |
| **SNAKE** | Wiggle the beam in a figure eight (ATP 1-02.1: oscillate an IR pointer in a figure eight about a target) |
| **PULSE** | Flash the beam |
| **STEADY** | Hold the beam still |
| **STOP** | Turn the beam off |
| **ROPE** | Circle an aircraft with the beam to show it the friendly position. **Can damage NVGs; not recommended for helicopters** |
| **MATCH SPARKLE** | Overlay a second IR mark on the first |
| **CONTACT SPARKLE** | (Pilot) I see the IR mark |

Gunship versions (Volume 2): "move SPARKLE 100 east", "freeze SPARKLE", "cease SPARKLE".

---

## 6. Marking the target at night

### 6.1 Sequence (from Volume 5 J9 and Volume 2)
1. **Line 7** of the 9-line says "**IR pointer**" (Volume 1 §3.6) **and** you give a coordinate or TRP talk-on. The IR mark confirms; it isn't the only mark.
2. **Pass the LTL** (laser-target line) in degrees magnetic in the remarks. Volume 1 says this is mandatory whenever a laser **or IR pointer** is the mark.
3. Start the IR mark **20–30 s before TOT**.
4. "**SPARKLE**" → pilot: "**CONTACT SPARKLE**".
5. If he can't find it: "**SNAKE**" (movement is easier to see) → when he has it, "**STEADY**".
6. He confirms the target at the end of the beam and its relation to the coordinate.
7. IN call → geometry check → "**CLEARED HOT**".
8. Keep the beam **on** until he tells you he's done, or until impact. Then "**STOP**".

### 6.2 The beam points back at you
The beam is a line from you to the target. The pilot can confuse which end is the target (Volume 1 §3.6). To prevent it:
- Always say **which end**: "SPARKLE, target is the **north** end of the beam."
- Pass your position and the LTL.
- Never use IR when the target is closer to the jet's run-in than you are, if you can avoid it.

### 6.3 Laser vs IR pointer
- **Laser designator:** guides the bomb, seen by the A-10C's spot tracker (if the bridge sends it). Not visible to the eye or NVGs in most setups.
- **IR pointer:** seen by NVGs, guides nothing. Used for correlation.
- **Use both** for an LGB at night: IR to correlate, laser to guide.

---

## 7. Marking yourself at night

The seventh JP 3-09.3 night question: mark your own position with IR, or watch the aircraft through NVGs instead?

- **IR strobe** on your position: tells the pilot where you are. Also tells every enemy with NVGs. **Only on request** or for danger close.
- **ROPE** the aircraft to show it where you are. Damages NVGs according to JFIRE; avoid it unless the pilot asks.
- **Your own grid** is always the first and safest way to tell him where you are.
- **Danger close at night:** strobe **on** for the attack, **off** as soon as he's off target.

**In the bridge (build item, untested in DCS):** ACE strobe attached, or the scroll-wheel **IR strobe ON / OFF** action, flashes an IR beam from your position in DCS. What the pilot sees, and what you brief:

- A **flashing** IR beam at your grid, 0.15 s lit every 1.5 s. It is not the steady SPARKLE on the target. Say it: "**Strobe is on me, steady SPARKLE is on the target.**"
- The calls are **house calls** on standard brevity (there is no strobe word in the brevity list, and none in JFIRE §5): you say "**Strobe on**", the pilot answers "**Visual**" (he sees your position) or "**Blind**" (he doesn't). **[13 Dec]** ATP 1-02.1 (25 Apr 2025, public release) defines VISUAL as sighting of a friendly aircraft *or ground position* and BLIND as no visual contact with a friendly ground position, so those two answers are real brevity. The same list has **BUZZSAW** (a chemical light-stick on a string, swung overhead to mark a friendly position) and **FLASHLIGHT** (a helicopter turns on its IR floodlight to help an escort see the ground), if you want a non-strobe mark. If **Blind**, hold still for one more cycle, then re-read your grid; don't move.
- Danger close only: strobe on, he calls **Visual**, you clear him, "**Strobe off**" as soon as he is off target.
- If Arma goes quiet the DCS side drops the strobe after 4 s, so a frozen game can't leave a false mark. If the pilot still sees one after you dropped it, say "**Strobe off, no mark on me**" and re-read your grid.
- If Test 8 shows the beam can't be seen, the bridge falls back to a flashing dot 15 m from you. That looks like a pointer spot: say "flashing dot at my position is not a target mark" in the brief.

---

## 8. IR safety and fratricide

- **Never the only mark** (Volume 1 §3.6). Always a coordinate or a talk-on as well.
- **Other IR sources** confuse the pilot (JP 3-09.3 night question 8). Your second troop's pointer, IR chemlights near the target and enemy IR all count. Brief that **only you** sparkle during an attack.
- **The enemy has NVGs** (assume it). Every second the beam is on is a second it points at you. Keep it short; move after.
- **Friendly IR near the target** may mean friendlies near the target. Treat an unexpected IR source as a reason to stop and check (Training Ladder inject `ir_decoy`).
- **NVG damage from ROPE**: JFIRE warns it. Don't do it unless asked.

---

## 9. Night control: type, timing and geometry

- **Type 2 is the default at night.** You usually can't see the jet at release. Volume 5 J9 uses Type 2 with an IR pointer plus a coordinate.
- **Type 1 at night** only when you can see both the jet (his lights or IR) and the target through NVGs. Rare.
- **Give more time.** Correlation takes longer; start marks 20–30 s before TOT, not 10.
- **Geometry for the beam:** JP 3-09.3 asks which run-in or FAH best shows the pointer, the beam and the target. Generally: a run-in **from your side**, slightly offset from the LTL, lets the pilot see the whole beam. Not straight down the beam (it looks like a dot) and not across it from the far side (it looks like it ends at you).
- **Laser rules still apply** (FAH outside ±10° and inside ±45° of the LTL).
- **Re-acquire after each impact.** Your NVGs bloom; so do his.

---

## 10. Moving and fighting at night on the ground (*Analysis*, built on Volumes 7 and 9)

- **Movement:** slower; more stops to look and listen. Use NVGs, but look under them occasionally for light sources.
- **Silhouettes:** skylines show up even at night. Stay below crests.
- **Light discipline:** no white light outdoors. Weapon lights only for CQB, in bursts (Volume 9 §16).
- **Noise:** sound carries further at night. ACE3 hearing applies to the AI too.
- **AI at night:** Arma AI sees worse at night but still better than you'd expect, especially if you're lit or moving fast. NVG-equipped AI sees IR strobes and chemlights.
- **Break contact at night:** smoke is much less useful (they may not see it, and you lose your view). Use darkness and distance instead; move further than you would in the day.
- **Navigation:** plan routes with the map in daylight before the mission. At night, rely on checkpoints you can recognize through NVGs (roads, rivers, buildings).

---

## 11. What the bridge has to carry (build list)

For night CAS to work, the bridge needs to put these into DCS so the pilot sees them:

| Item | Bridge mechanism | Status |
|---|---|---|
| Your IR pointer spot on the target | `Spot.createInfraRed` from a ground unit at your position to the target point | **Phase 0 Test 3** checks it |
| Your laser spot | `Spot.createLaser` with your code | **Phase 0 Test 3** |
| Your IR strobe / your position | `strobe` / `strobeoff` messages: a unit spawned at your position flashes an IR beam straight up (0.15 s every 1.5 s); dropped after 4 s without a refresh | **Built; untested in DCS.** Phase 0 Test 8 decides beam-up or ground-dot. ACE strobe class name must be verified (`strobe_classes`) |
| IR chemlights / IR grenades near the target | Same as the strobe | Not yet designed; low priority |
| Mission date, time and weather | Set both sims identically | Scenario generator writes both (§ generator README) |
| The jet's IR pointer back into Arma (MATCH SPARKLE) | Read the A-10C's TGP IR marker from DCS, draw a beam in Arma | **Future**; not in Phase 1 |

Until those pass their tests, night events (J9 and night CQB) stay on the ladder but may have to be run with **talk-on plus coordinates only**.

---

## 12. Night pre-mission checklist

- [ ] Moon phase, rise and set for the mission date and time; same date in both sims.
- [ ] NVGs, IR pointer, IR strobe and spare batteries in your kit.
- [ ] Only **you** sparkle during attacks; second troop's IR pointer off.
- [ ] Planned run-ins show the beam (offset from the LTL, from your side).
- [ ] Bridge IR pointer and laser tested with the pilot before step-off.
- [ ] Own-position marking agreed: strobe on request only.
- [ ] Routes and checkpoints recognizable at night.

---

## 13. Night drills (graded)

| # | Drill | Standard for Q |
|---|---|---|
| N1 | NVG and IR kit handling | Pointer on/off, strobe on/off, NVGs on/off, all without looking at keybinds, in under 30 s |
| N2 | Night navigation | 2 km route through 4 checkpoints at night; within 50 m of each |
| N3 | Night OP | Set up unseen by an NVG-equipped AI patrol |
| N4 | SPARKLE dry | Full IR mark sequence with the pilot; correct target confirmed with coordinates; **dry** |
| N5 | Night LGB | IR to correlate, laser to guide; hit; beam on for under 60 s |
| N6 | IR decoy | A second IR source appears; you catch it and resolve it before clearing |
| N7 | Night danger close | Strobe on for the attack only; parallel run-in; correct weapon for the distance |
| N8 | Night CQB | Volume 9 CQB-11 standards |

These feed Training Ladder **J9** and the night currency rule.

---

## 14. Sources
- JFIRE (2023) IR brevity and IR pointer warnings, via Volumes 1 §3.6 and 2 §7.2 of this set. In your folder.
- JP 3-09.3 *Close Air Support* (2009), Appendix C night planning, via Volume 3 §13. In your folder.
- Volumes 1, 2, 3, 5, 7, 9 of this set; the bridge design (`docs/design/bridge.md`) §7 and Phase 0 Test 3.

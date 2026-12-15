# Ground Weapons for the Solo JTAC

*Volume 14 of the Arma 3 fires set. Written 13 Dec 2026. The blue (US) and red (Russian-pattern OPFOR) infantry kits: what each squad carries, how far each weapon reaches, the safety distances that matter when you're beside it, and what each one means for a solo JTAC working with a DCS pilot. Every figure is taken from a public-release manual listed in §12. Paragraphs marked **(Analysis)** are my translation to Arma 3 and DCS, not doctrine. Class names marked 🔶 need confirming in game (use the script in Volume 4 §1).*

Employment-level data only: calibers, ranges, round types, safety distances and roles. No maintenance, manufacturing or improvised-weapon detail.

---

## 1. How to use this volume

- **Before the mission:** read §2 and §7 to know who is on the ground on each side, then §9 to know which enemy weapons can reach the aircraft.
- **At the OP:** §4 (backblast and danger areas) tells you where not to stand. §6 tells you which ground weapons can mark a target for the pilot.
- **In the 9-Line:** use §3 and §8 to describe the threat ("PKM and RPG-7, no MANPADS observed") and to judge whether friendly direct fire can do the job before you call air.

## 2. Blue squad organization

Source: ATP 3-21.9 (June 2025), which says Stryker rifle squads are organized the same as Infantry BCT squads, with a vehicle and crew added.

| Element | Who | Weapons |
|---|---|---|
| Rifle squad | Squad leader + two fire teams (+ vehicle commander and driver if mounted) | — |
| Fire team | Team leader, automatic rifleman, grenadier, rifleman | M4, M249, M320/M203, M4 |
| Rifleman's added duty | May be the squad's antitank specialist or designated marksman | AT4/M72 or a marksman rifle |
| Weapons squad | Squad leader + two medium machine gun teams (gunner, assistant gunner) | M240 (ATP 3-21.9: M240L, effective to 800 m) |

**Not covered by the sources on hand:** the Next Generation Squad Weapons (XM7 rifle, XM250 automatic rifle). None of the manuals in the set mention them. If your mod set has them, treat them as 🔶 and don't borrow M4/M249 numbers.

## 3. Blue weapons data

### 3.1 Rifles, automatic rifle, machine guns

| Weapon | Caliber | Max effective range | Max range | Rates of fire | Source |
|---|---|---|---|---|---|
| **M4 carbine** | 5.56 mm | Point 500 m, area 600 m | 3,600 m | Semi 45 rpm, burst 90 rpm, sustained 12–15 rpm; cyclic 700–900 | FM 3-22.9 Table 2-1 |
| **M16A4 rifle** | 5.56 mm | Point 550 m, area 600 m | 3,600 m | As M4 | FM 3-22.9 Table 2-1 |
| **M249** | 5.56 mm | Bipod: point 600 m, area 800 m. Tripod area 1,000 m. Grazing 600 m | 3,600 m | Sustained 50 rpm, rapid 100 rpm, cyclic 850 | FM 3-21.8 Table A-1 |
| **M240B/L** | 7.62 mm | Bipod: point 600 m, area 800 m. Tripod: point 800 m, area 1,100 m. Suppression 1,800 m. Grazing 600 m | 3,725 m | Sustained 100 rpm (barrel change every 10 min), rapid 200 rpm (every 2 min), cyclic 650–950 | FM 3-21.8 Table A-1; TC 3-22.240 Table 2-1 |
| **M2 .50 cal** | 12.7 mm | Point 1,500 m (single shot), area 1,830 m; "approximately 1,829 m" in TC 3-22.50 | 6,764 m (TC 3-22.50: 6,767 m) | Sustained 40 rpm, rapid 40 rpm, cyclic 450–550 | FM 3-21.8 Table A-1; TC 3-22.50 |
| **MK 19** | 40 mm grenade | Point 1,500 m, area 2,212 m | 2,212 m | Sustained 40 rpm, rapid 60 rpm, cyclic 325–375 | FM 3-22.27 Table 1-1 |

**Machine gun notes**
- M240 basic load for a three-man crew: 900–1,200 rounds (FM 3-22.68).
- **Tracer burnout about 900 m** for both M249 (M856) and M240 (FM 3-21.8 Table A-2, TC 3-22.240). Beyond that the gunner can't see his own fall of shot, and you can't use his tracer as a mark (§6).
- TC 3-22.240 notes the M240 tripod figures (1,800 m area, 800 m point) are for the M122A1 or M192 tripod.

### 3.2 Grenade launchers

| Weapon / round | Max effective range | Max range | Arming | Casualty radius | Minimum safe distance | Source |
|---|---|---|---|---|---|---|
| **M320** (stand-alone or under-barrel) | Area 350 m, point 150 m | 400 m | — | — | — | TM 3-22.31 Table 1-1 |
| **M203** | Fire-team area 350 m, vehicle or weapon point 150 m | 400 m | **14 to 38 m** | — | Combat **31 m**; training (unprotected, HE) **165 m** | TM 3-22.31 Table D-1 |
| **40 mm HE** (M406) / **HEDP** (M433) | — | — | — | **5 m** (HE) | — | TM 3-22.31 (sensing paragraph) |
| **MK 19 M430 HEDP** | — | — | **18–30 m** | **15 m**; penetrates 2 in of steel at 0° | — | FM 3-22.27 |
| **MK 19 M383 HE** | — | — | **18–36 m** | 15 m wound radius | — | FM 3-22.27 |

TM 3-22.31 warns: **don't fire overhead through trees**. Rounds may arm at 14 m and can deflect off branches or structures.

Other 40 mm rounds in TM 3-22.31: M781 training practice, M585 star cluster, M583/M661/M662 star parachute (white, green, red), and the **M713 (red), M715 (green), M716 (yellow) ground marker** smoke rounds. See §6 for marking.

### 3.3 Hand grenades and pyrotechnics (TC 3-23.30)

| Item | Key figures |
|---|---|
| **M67 fragmentation** | Fuze delay 4.0–5.5 s. Average throw 35 m. Effective casualty radius **15 m**, killing radius **5 m**, but **fragments can travel up to 230 m** |
| **M18 colored smoke** | Red, yellow, green or violet (top color = smoke color). Fuze delay 1.0–2.3 s. Average throw 35 m. **Burns 50 to 90 s** |
| **M126A1 (red) / M127A1 (white) star parachute** | Rise to 200–215 m. M126 burns 50 s, M127 burns 25 s. Descend about 2.1 m/s. Visible 50 to 58 km at night |

TC 3-23.30 warns: don't use M18 or AN-M8 smoke in enclosed spaces (burning grenades consume oxygen; a mask doesn't supply it), and M18s can start fires in dry vegetation.

### 3.4 Shoulder-launched munitions and missiles

| Weapon | Caliber | Max effective range | Max range | Minimum arming | Source |
|---|---|---|---|---|---|
| **M136 AT4** | 84 mm HEAT | 300 m | 2,100 m | 10 m | FM 3-21.8 Table B-1; ATP 3-21.8 Table D-1 |
| **M136A1 AT4-CS** (confined space) | 84 mm | 300 m | 2,100 m | 10 m | ATP 3-21.8 Table D-1 (see note) |
| **M72A3 LAW** | 66 mm | Stationary 200 m, moving 165 m | 1,000 m | 10 m | FM 3-21.8 Table B-1 |
| **M72A7 improved LAW** | "60-mm" as printed (§11) | 220 m (FM 3-21.8, 2007); 200 m (ATP 3-21.8) | 1,400 m | 25 m | Both tables |
| **M141 BDM** (bunker defeat) | 83 mm | 500 m | 2,000 m | 15 m | Both tables |
| **Javelin** | Missile | 2,000 m (M98A1 CLU); 2,500+ m (M98A2 CLU, ATP 3-21.8) | — | Minimum engagement: **top attack 150 m, direct attack 65 m** | **TC 3-22.37 Table 1-1** (2,000 m, both minimums); FM 3-21.8 Table B-2; ATP 3-21.8 Table D-2 (M98A2 range) |

Javelin flight time is about **14 s at 2,000 m**, and it can be fired from inside a room of at least 15 × 12 × 7 ft (TC 3-22.37 Table 1-1, p. 1-3; checked against the manual 14 Dec 2026).

**Javelin timing and modes (TC 3-22.37):**
- **Top attack is the default** when the seeker is activated (p. 1-17). **Direct attack can only be selected after seeker cooldown and before lock-on** (p. 1-18). Use direct attack for a target under cover, where top attack would hit the overhead structure.
- **Seeker cooldown takes about 10 s** (pp. 4-2, 4-19). The **battery coolant unit (BCU) gives 4 minutes** of seeker time, is single-use and can't be recharged (p. 1-12). Start the seeker only when you are ready to engage.
- The CLU's **night vision sight takes 2.5 to 3.5 minutes to cool down** (pp. 4-2, 4-19). At night, power the CLU up before you need it.

**Column note:** ATP 3-21.8's Table D-1 lost its column headers in extraction. I matched columns by caliber, weight and velocity against FM 3-21.8 Table B-1, which kept its headers. The AT4-CS figures (17.0 lb, 225 m/s, 300 m, 10 m arming) are the second 84 mm column. Confirm this against the PDF page before you rely on it.

### 3.5 M18A1 Claymore (FM 20-32)

Fires steel balls in a **60° fan** up to 2 m high, with a **casualty radius of 100 m**. **Forward danger radius for friendly forces: 250 m.** Backblast is unsafe in the open **16 m to the rear and sides**, and anyone within **100 m to the rear and sides** should be under cover against secondary missiles.

## 4. Where not to stand: backblast and danger areas

These are the numbers that matter when you're lying next to the squad's AT gunner at the OP.

| Weapon | Area behind the launcher | Source |
|---|---|---|
| **M136 AT4** | **100 m to the rear in a 90° fan.** Must not be fired from an enclosure | TM 3-23.25 |
| **M136A1 AT4-CS** | Designed to fire from an enclosure; see TM 3-23.25 Figure 2-5 for the confined-space area | TM 3-23.25 |
| **M72A2/A3 LAW** | **40 m** to the rear, split into a danger zone and a caution zone | TM 3-23.25 |
| **M72A4–A7 LAW** | **70 m** to the rear | TM 3-23.25 |
| **M141 BDM** | Hearing hazard out to **445 m** left, right and rear without ear protection | TM 3-23.25 Figure 2-3 |
| **Javelin** | Primary danger zone **25 m in a 60° cone**; caution zone to **100 m** | FM 3-21.8 Table B-2 |
| **Claymore** | 16 m unsafe in the open; cover within 100 m; 250 m forward | FM 20-32 |
| **40 mm HE** | Combat minimum safe distance **31 m** from the burst | TM 3-22.31 |

**Cold weather:** Volume 13 notes ATP 3-90.96 doubles back-blast areas in cold, dry air.

**(Analysis) Game use:** ACE3 models launcher backblast from its own config values, which are far smaller than these TM figures (§11.1: ACE3 gives the AT4 10 m against the TM's 100 m). Stand where the TM says even if ACE3 would let you get closer, because that is the habit you want for real-world-style play.

## 5. Weapons control status

TC 3-22.240 and TC 3-22.50 use the same three statuses:

| Status | Meaning |
|---|---|
| **WEAPONS HOLD** | Engage only if engaged or ordered to engage |
| **WEAPONS TIGHT** | Engage only if the target is positively identified as enemy |
| **WEAPONS FREE** | Engage targets not positively identified as friendly |

The manuals add that a weapons control status and a weapons safety status work together to prevent fratricide and limit collateral damage.

**(Analysis) JTAC use:** say the ground status in your situation update to the pilot ("friendlies weapons tight"). It tells him how jumpy the ground force is, and it's one more reason a talk-on must be explicit about where friendlies are.

## 6. Marking a target with ground weapons

| Mark | What the source says | (Analysis) Use for CAS |
|---|---|---|
| **40 mm ground marker** M713 red, M715 green, M716 yellow (TM 3-22.31) | Fired from the M320/M203 | Out to about 350 m. Colored smoke on the target is a standard CAS mark; call the color and let the pilot confirm it ("Mark is green smoke") |
| **M18 smoke grenade** (TC 3-23.30) | Burns 50–90 s, thrown about 35 m | Marks **your own** position, not the target. Time the throw so the smoke is up when the pilot is looking |
| **Machine gun tracer** | Burns out about 900 m (M249, M240) | Tracer into a target is a usable mark inside 900 m. Beyond that, use another mark |
| **Star parachute** (TC 3-23.30) | 200–215 m high; visible 50–58 km at night | Illumination, not a mark. It washes out NVGs; tell the pilot before it goes up |

## 7. Red squad organization

The source set is thin here.

- **WEG 2015:** an OPFOR squad is **9 to 10 personnel counting the vehicle crew**, and teams are 3 to 4.
- **WEG 2015:** **every OPFOR infantry squad has an SVD-equipped designated marksman.**
- **WEG 2015 (RPG-22):** the disposable launcher has no dedicated grenadier, but **all soldiers train to use it**.
- **TC 7-100.2:** a marksman normally supports an infantry squad with a scoped weapon.

The exact weapon count per squad (how many RPK-74 or PKM, how many RPG-7) is **not in the files on hand**; it is in TC 7-100.4 (Hybrid Threat Force Structure). Until then, use **(Analysis)** a working mix that matches the WEG notes: AK-74M riflemen, one or two with GP-25/30 under-barrel launchers, one RPK-74 or PKM, one RPG-7V gunner with an assistant, one SVD marksman, and disposable RPGs spread across the squad.

## 8. Red weapons data (Worldwide Equipment Guide 2015, Vol 1)

### 8.1 Rifles and machine guns

| Weapon | Caliber | Effective range | Max range | Rates of fire | Notes |
|---|---|---|---|---|---|
| **AK-74 / AK-74M** | 5.45×39 mm | 500 m | 800 m | Cyclic 600; practical auto 100, semi 40 | 30-round magazine (RPK-74 40-round fits). 7N10 AP: 16 mm mild steel at 300 m |
| **RPK-74** | 5.45×39 mm | 800 m (ball); 1,000 m (7N10) | 1,000 m | Cyclic 600; practical auto 150, semi 50 | Squad support version of the AK-74 |
| **PKM / PKP Pecheneg** | 7.62×54R | Practical: day 1,000 m, night 300 m (PKM) | 3,800 m (PKM) | Cyclic 650; practical 250 (PKM), up to 600 (PKP) | 100/200-round belts. Crew 2. PKP has a fixed barrel |
| **SVD Dragunov** | 7.62×54R | 600 m ball; **1,000 m with scope** (sniper round); 800 m without | — | 30 rpm | PSO-1 4× sight. Night 300 m (ball), NSPU-3 night sight extends to 1,000 m |
| **NSV / Kord** | 12.7×108 mm | Ground 2,000 m, **AA 1,000 m**, armor 800 m, night 1,000 m | 7,850 m | Cyclic 680–800, practical 100 | Often on tank turrets as an AA gun; tripod version for infantry |

### 8.2 Grenade launchers

| Weapon | Range | Arming / minimum | Casualty radius | Notes |
|---|---|---|---|---|
| **GP-25 / GP-30** under-barrel (VOG-25, 40 mm caseless) | Max 400 m | Arms at 10–40 m | 6 m (90% at 10 m) | Self-destructs in 14–19 s. VOG-25P bounds and bursts 0.5–1.5 m above impact. GRD-40 smoke screens at 50, 100 or 200 m for at least 60 s |
| **AGS-17 / AGS-30** (30 mm) | Direct fire 700 m, effective 1,200 m, indirect 1,730 m (AGS-30: 2,100 m) | Minimum 50 m | 15 m (90% at 7 m) | Crew 3. Practical rate 60–100 rpm |

### 8.3 Antitank and flame weapons

| Weapon | Effective range | Penetration (armor) | Notes |
|---|---|---|---|
| **RPG-7V, PG-7V** | 500 m (300 m vs moving) | 300 mm | Crew 2; assistant on the gunner's left. Combat load 5 rockets. 4–6 rpm. **Not fired from inside a building** |
| **RPG-7V, PG-7VM** | 500 m | 330+ mm | Replaced PG-7V in Russian service in 1969 |
| **RPG-7V, PG-7VL** | 300 m | 600 mm | — |
| **RPG-7V, PG-7VR** (tandem) | 200 m | 750+ behind ERA, 950+ conventional | Same warhead family as RPG-29 |
| **RPG-22** (disposable) | 250 m | 390 mm | **Backblast out to 30 m behind**, so not fired from inside a building |
| **RPG-27** (disposable) | 200 m | 750+ behind ERA, 950+ conventional | Disposable RPG-29 equivalent |
| **RPG-28** (disposable) | 300 m | Up to 1,000 mm, defeats ERA | 125 mm tandem. Introduced 2011 |
| **RPG-29** | 500 m AT; 800 m with HE | 750+ behind ERA, 950+ conventional | Crew 2. Can go on a tripod |
| **RPO-A Shmel** (thermobaric) | 200 m with iron sight, 600 m effective, 1,000 m indirect; minimum 20 m | — | **Can be fired from enclosures of 60 m³ or larger.** WEG compares the blast to a 122 mm HE round. Shmel-M: 800 m, 300 m direct |

**ATGMs** (Kornet-E, AT-13 and others) and **MANPADS** are in the WEG and in Volume 6. They are vehicle or team weapons rather than squad kit, so they aren't repeated here.

## 9. Which red ground weapons threaten the aircraft

From §8: the **NSV/Kord is rated 1,000 m effective against aircraft**, and **PKM practical day range is 1,000 m** (the WEG gives ground ranges for the PKM, not an AA figure). TC 3-22.240 (¶C-38) and FM 3-21.8 also give US machine guns a self-defense role against low-flying, low-performance aircraft (FM 3-21.8: "about 800 meters maximum effective range" for that role), so assume the enemy's guns will do the same.

**(Analysis) Planning rule:** keep the A-10's run-in and pull-off above about 1,000 m slant range from any known 12.7 mm position, and above small-arms range (500–1,000 m) from any enemy infantry. MANPADS (Volume 6) push the floor much higher; when MANPADS are suspected, that threat sets the altitude, not the guns. Treat RPGs as a threat to helicopters hovering or landing inside about 500 m, even though no source here rates them as air defense.

## 10. Blue versus red at a glance (Analysis)

| Range band | Blue reach | Red reach | What it means for the JTAC |
|---|---|---|---|
| 0–50 m | Everything; 40 mm and MK 19 not armed | Everything; AGS-17 minimum 50 m | Too close for air unless danger close (Volume 8) |
| 50–300 m | Rifles, M249, M320 (≤350 m), AT4 | AK-74, RPK, GP-25 (≤400 m), all RPGs | Ground fight. Air only for a target the squad can't defeat (bunker, armor) |
| 300–600 m | M4 area, M249, M240, M141 BDM (≤500 m) | AK-74 (≤500 m), RPK, PKM, SVD, RPG-7 (≤500 m), RPG-29 | Normal CAS band. Mark with tracer or 40 mm ground marker |
| 600–1,200 m | M240 tripod, M2, MK 19, Javelin | PKM, SVD with scope (≤1,000 m), AGS-17 (≤1,200 m), NSV | Enemy MG and AGL can reach you; air is the best answer |
| 1,200 m+ | M240 suppression (1,800 m), M2, MK 19, Javelin (2,000 m) | NSV (2,000 m ground), AGS-30 indirect (2,100 m) | Javelin and M2 overmatch most red squad weapons out here |

TC 3-22.240 describes **range overmatch**: engaging from 10 to 20 percent beyond the threat's reach, about 40–80 m at 500 m, or 15–40 seconds of enemy movement. The blue machine guns and Javelin give that overmatch against the red squad; the PKM and SVD close most of it.

## 11. Arma 3 and ACE3 mapping

✅ = the class name appears in ACE3's own RHS compatibility configs (`addons/compat_rhs_usf3`, `compat_rhs_afrf3`, ACE3 master cloned 13 Dec 2026), so RHS defines it. 🔶 = my best-known name, not found there; confirm with the Volume 4 §1 script (point it at `CfgWeapons` or `CfgVehicles`).

| Real weapon | RHS class name |
|---|---|
| M4A1 | `rhs_weap_m4a1` ✅ (also `rhs_weap_m4a1_blockII` ✅) |
| M16A4 | `rhs_weap_m16a4` ✅ |
| M4A1 + M203 | `rhs_weap_m4a1_m203` 🔶 |
| M249 | `rhs_weap_m249_pip_L` ✅ (also `rhs_weap_m249`, `_pip`, `_pip_S` ✅) |
| M240B | `rhs_weap_m240B` 🔶 (ACE3 only names the parent `rhs_weap_m240_base`) |
| M320 | `rhs_weap_M320` 🔶 (parent `rhs_weap_M320_Base_F` ✅) |
| M136 AT4 | `rhs_weap_M136` ✅ (`_hedp`, `_hp` variants 🔶) |
| M72A7 | `rhs_weap_m72a7` 🔶 |
| M3 MAAWS (Carl Gustaf) | `rhs_weap_maaws` ✅ |
| SMAW | `rhs_weap_smaw` ✅ |
| Javelin | `rhs_weap_fgm148` ✅ |
| Stinger | `rhs_weap_fim92` ✅ |
| M2 (static) | `RHS_M2StaticMG_D` 🔶 (parent `RHS_M2StaticMG_MiniTripod_base` ✅) |
| MK 19 (static) | `RHS_MK19_TriPod_D` 🔶 (parent `RHS_MK19_TriPod_base` ✅) |
| AK-74M | `rhs_weap_ak74m` ✅ |
| AK-74M + GP-25 | `rhs_weap_ak74m_gp25` 🔶 |
| RPK-74 | parent `rhs_weap_rpk74_base` ✅; exact variant 🔶 |
| PKM / PKP | `rhs_weap_pkm`, `rhs_weap_pkp` ✅ |
| SVD | `rhs_weap_svdp` ✅ (also `rhs_weap_svd`, `rhs_weap_svds`, `_npz` and `_wd` variants ✅) |
| RPG-7 | `rhs_weap_rpg7` ✅ |
| RPG-26 / RPG-18 (disposable) | `rhs_weap_rpg26`, `rhs_weap_rpg18` ✅ |
| Igla / Strela (MANPADS) | `rhs_weap_igla`, `rhs_weap_strela` ✅ |
| Kord (static) | `rhs_KORD_MSV` ✅ |
| AGS-30 (static) | `RHS_AGS30_TriPod_MSV` ✅ |
| SPG-9 | `rhs_weap_SPG9` ✅ |

### 11.1 ACE3 backblast against the manuals

ACE3's overpressure framework applies damage in a cone behind the launcher. Its documentation defines `angle` as degrees from the rear axis **toward each side** (a half-angle) and `range` in meters. A launcher with no value of its own takes ACE3's default: **range 10 m, angle 60°**. Values below are from ACE3's RHS compatibility configs.

| Launcher | ACE3 range | ACE3 angle (each side) | Manual danger area | Gap |
|---|---|---|---|---|
| M136 AT4 | 10 m | 50° | 100 m, 90° fan (TM 3-23.25) | ACE3 is **10× shorter** |
| M3 MAAWS | 15 m | 70° | Not in the set (needs TC 3-22.84) | — |
| SMAW | default 10 m | 45° | Not in the set | — |
| Javelin | 8 m (inherits vanilla Titan) | 40° | 25 m, 60° cone; caution to 100 m (TC 3-22.37 Table 1-1, Fig A-1; also FM 3-21.8) | ACE3 is about 3× shorter on the danger zone |
| Stinger | 6 m | 40° | Not in the set | — |
| RPG-7 | default 10 m | 40° | Not in the WEG | — |
| RPG-26 | 10 m | 50° | — | — |
| RPG-18 | 10 m (inherits RPG-26) | 45° | — | — |
| Igla | 6 m | 40° | — | — |

*(Analysis)*: ACE3 only models the zone where the blast hurts you; the manual figures are the full safety area. Plan your position on the manual numbers (§4). In game, anyone inside ACE3's cone takes damage, so a squadmate 15 m behind an AT4 is unhurt in ACE3 but would be inside the real 100 m danger area.

### 11.2 Javelin in Arma against TC 3-22.37

From ACE3 source (`addons/javelin`, `addons/missileguidance`, master, 14 Dec 2026):

| Item | TC 3-22.37 | ACE3 | Note |
|---|---|---|---|
| Which launcher | M98A1 CLU + round | ACE's Javelin sight and guidance apply to the **vanilla Titan** launchers (for example `launch_B_Titan_short_F`) | For **RHS `rhs_weap_fgm148`**, ACE's RHS compat only adjusts the warhead penetrator (`rhs_ammo_M_fgm148_AT_penetrator`). Lock and guidance are RHS's own, which I couldn't inspect. Test it in game |
| Modes | Top attack (default), direct attack | Fire modes `Single` = direct (`JAV_DIR`), `TopDown` = top attack (`JAV_TOP`) | Check which mode comes up first and switch to top attack yourself |
| Lock | After about 10 s seeker cooldown | No cooldown; lock needs at least **3 s** on target | |
| Seeker time | 4 min per BCU | No limit | |
| Range | 2,000 m max effective (M98A1) | Lock search out to **2,500 m** | Matches the M98A2 figure, not the M98A1 |
| Minimum range | 150 m top, 65 m direct | Not enforced (`seekerMinRange = 0`) | |
| Backblast | 25 m / 60° cone, caution to 100 m | 8 m, 40° each side | See §11.1 |

**House rules to close the gap (Analysis):** count about 10 s from seeker on before you take a lock; treat the seeker as dead 4 minutes after you switch it on unless you fire; don't engage inside 150 m in top attack or 65 m in direct; keep the real 25 m / 100 m backblast area clear behind you, not ACE's 8 m.

**(Analysis) Where Arma differs:**
- **Ranges:** the TM numbers are for hitting reliably. Arma lets you hit further with the right optic and a still target. Use the TM numbers for planning, not Arma's maximum.
- **Backblast:** ACE3's overpressure uses its own, much smaller values (see §11.1).
- **Fragmentation:** ACE3's frag model throws fragments much further than the casualty radius, like the real M67 warning (230 m). Use the real casualty radius for planning and the 230 m figure for "get down".
- **RPG-22 and RPG-27** are not in ACE3's RHS AFRF configs; the RPG-26 and RPG-18 ✅ stand in for disposable launchers.

## 12. Sources

All approved for public release unless noted. Distribution-limited sources are not quoted in this volume.

| Source | Used for |
|---|---|
| FM 3-22.9, Rifle Marksmanship M16-/M4-Series (2003), Table 2-1 | M4, M16A4 |
| TC 3-22.37, Javelin — Close Combat Missile System, Medium (13 Aug 2013), Table 1-1, pp. 1-12 to 1-18, 4-2, 4-19, Fig A-1 | Javelin ranges, modes, timing, backblast (primary source) |
| FM 3-21.8, The Infantry Rifle Platoon and Squad (28 Mar 2007), Tables A-1, A-2, B-1, B-2 | Machine guns, SLMs, Javelin cross-check |
| ATP 3-21.8, Infantry Platoon and Squad (appendix D), Tables D-1, D-2 | SLM and Javelin cross-check |
| ATP 3-21.9, Stryker Infantry Rifle Platoon and Squad (24 Jun 2025) | Squad organization |
| TC 3-22.240, Medium Machine Gun (28 Apr 2017), Tables 1-2, 2-1 | M240, weapons control status, overmatch |
| FM 3-22.68, Crew-Served Machine Guns (21 Jul 2006) | M240 basic load and data |
| TC 3-22.50, Heavy Machine Gun M2 (19 May 2017) | M2 ranges, weapons control status |
| FM 3-22.27, MK 19 (28 Nov 2003) | MK 19 data and ammunition |
| TM 3-22.31, 40-mm Grenade Launchers (17 Nov 2010, C1), Tables 1-1, D-1 | M320, M203, 40 mm rounds |
| TM 3-23.25, Shoulder-Launched Munitions (15 Sep 2010) | Backblast areas |
| TC 3-23.30, Grenades and Pyrotechnic Signals (22 Nov 2013) | M67, M18, star parachutes |
| FM 20-32, Mine/Countermine Operations (with C1–C4) | Claymore |
| Worldwide Equipment Guide 2015, Vol 1 Ground Systems (TRADOC G-2) | All red weapons and squad notes |
| ACE3 source (github.com/acemod/ACE3, master, cloned 13 Dec 2026): `compat_rhs_usf3`, `compat_rhs_afrf3`, `overpressure`, overpressure framework wiki; `javelin` and `missileguidance` (14 Dec 2026) | Class names, in-game backblast values, Javelin lock and modes |
| TC 7-100.2, Opposing Force Tactics (2011) | Marksman role |

**Distribution C, not quoted here** (private repo only if used): TM 9-1005-313-10 (M240), TM 9-1005-347-10 (M2A1), TM 9-1005-319-10 (M16/M4, 2010). **Commercial, cross-check only:** THULS leader's handbook.

### Known gaps and open items

- **M3 MAAWS (Carl Gustaf):** RHS has it (`rhs_weap_maaws` ✅), so this gap matters in game. ATP 3-21.8 Tables D-8 and D-9 lost their column headers in extraction, so I left those figures out. Needs TC 3-22.84.
- **"60-mm" M72A7:** both FM 3-21.8 and ATP 3-21.8 print 60 mm; ATP 3-21.8 elsewhere calls the M72 a 66 mm weapon. Treat the caliber as unconfirmed.
- **Red squad weapon mix and red hand grenades:** not in the set. Needs TC 7-100.4 or a newer WEG.
- **NGSW (XM7, XM250):** not in the set.
- **GP-25/GP-30:** the WEG section header says "30mm", but the round data is the 40 mm VOG-25 caseless grenade. This volume uses 40 mm.

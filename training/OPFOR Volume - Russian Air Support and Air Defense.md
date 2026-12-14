# OPFOR Volume: Russian Air Support and Air Defense

*Volume 6 of the Arma 3 fires set. How the red side actually gets air support and defends against it, for the players on the other team.*

Compiled 12 Dec 2026 from public sources: the US Army's *ATP 7-100.1 Russian Tactics* (2024) and TRADOC threat products, CNA's 2023 study of Russian combat air power, RUSI, the Joint Air Power Competence Centre, and defence press. Anything that's my own adaptation for Arma is marked **Analysis** or **house rule**.

> **Honest gap.** No public source describes a standard Russian radio format equivalent to the 9-line, or detailed Russian forward-air-controller procedures. §3 is a **house-rule brief** built from what *is* documented about how Russian targets reach the aircraft. Don't treat it as real Russian doctrine.

---

## 1. Who provides air support

| Source | What it is | Notes |
|---|---|---|
| **VKS frontline aviation** | Air force jets: Su-25 (attack), Su-34 (fighter-bomber), Su-30SM/Su-35 | ATP 7-100.1 describes VKS support to the ground forces as long-range aviation, frontline aviation and integrated air defense |
| **Army aviation** | Attack helicopters: Ka-52, Mi-28, Mi-24/35 | |
| **At battalion level** | **Nothing organic.** A battalion or battalion tactical group has no helicopters and normally no dedicated forward air controller | If aviation supports a battalion, **brigade or division provides the forward air controller** (ATP 7-100.1) |

**Analysis:** Russian doctrine leans on artillery and rocket fires for tactical lethality, not CAS. CNA's study says Russia invested little in CAS sensors, weapons and training for that reason. For your games, red CAS should feel **scarcer, slower to arrive and less precise** than blue's, and red should reach for artillery first.

---

## 2. How targets get to the aircraft

What's documented:
- **Coordinates, not talk-ons.** Without modern targeting pods, CNA judges that Russian jets can only reliably hit fixed targets that friendly troops, human sources or drones identified in advance.
- **SVP-24** (fitted to Su-25SM3 and others) lets forward air controllers send standardized target coordinates to the aircraft, which then **releases automatically** without the pilot having to find the target. In Syria this reportedly improved accuracy from around 100 m misses to **30–40 m**.
- **Strelets**, the Ratnik soldier C2 system, was used in Syria to send target data to strike aircraft.
- **Forward air controllers do exist.** Russian MoD releases describe Su-25 rocket strikes where "target engagement was confirmed by the forward air controller".
- **Drones** feed artillery and strike complexes; ATP 7-100.1 describes tactical UAS tied into the automated control systems of maneuver and artillery units.

**Sensors are the weak point (CNA):** no modern targeting pods on fast jets; the Su-34's Platan has a narrow view and no thermal mode; the Su-25SM3's and Su-24M's systems are worse; Su-35S and Su-30SM have to use the missile's own seeker to find targets.

---

## 3. Red air request brief (house rule)

A structured brief for red players that reflects how targets actually move in the Russian system: **coordinates from a drone or observer, relayed by a forward air controller at brigade, released on coordinates.**

| Line | Content |
|---|---|
| 1 | Requesting unit and controller call sign |
| 2 | Target type and number ("two armoured vehicles", "strongpoint in building") |
| 3 | **Target coordinates** (grid) and **source** (drone / observer / recon) |
| 4 | Target elevation |
| 5 | **Own troops:** direction and distance from target |
| 6 | Marking of own troops (smoke colour, flares) |
| 7 | Desired weapon and effect (rockets, bombs, guided missile; destroy / suppress) |
| 8 | Time on target / window |
| 9 | Threats (MANPADS, AAA seen) |

**Red procedure rules (house rule):**
- **Request goes up to brigade** (Zeus / red command), not straight to the aircraft. Add a realistic delay: **10–20 minutes** for jets, **5–10** for helicopters already airborne.
- **Coordinate attack only** for jets: the pilot releases on the grid. No talk-ons. Expect **30–40 m** misses with SVP-24-style systems.
- **The FAC confirms results** afterwards from the drone feed or observers.

---

## 4. Red tactics by era (pick one per scenario)

CNA's study of 2022–23 shows Russian CAS changing quickly once Ukrainian MANPADS and air defense started killing aircraft.

| Era / style | What it looks like | Result (CNA, JAPCC, press) | Arma use |
|---|---|---|---|
| **Low-level daylight attacks** (first week, Mar 2022) | Su-25, Su-34 and helicopters attack at low level with unguided bombs and rockets | "Almost no significant results"; about 10 jets and as many helicopters lost in the first week | Early-war or overconfident red. High risk for red pilots |
| **Night low-level** | Su-34 and Ka-52 penetrate at night | Stopped by April 2022 once Ukrainian MANPADS teams had night vision | Night raids while blue lacks NVGs |
| **Standoff rocket lobbing** (main style from mid-2022) | Su-25s and Ka-52/Mi-28/Mi-24 pitch up and **loft S-8 and S-13 rockets** from a distance | Compared to a **122 mm Grad barrage**: good for area suppression, not accurate against individual vehicles or positions | **The default red CAS.** Treat as area fire, not precision |
| **Medium-altitude precision on fixed targets** | Su-34/Su-30SM with Kh-29 laser/TV missiles, occasionally satellite-guided KAB, several km behind the line | Closer to interdiction than CAS | Strikes on known blue positions or buildings |
| **Helicopter ATGM shots** | Mi-24/35 fire anti-tank missiles from limited standoff | | Against visible blue vehicles |
| **Glide bombs** (2023 on) | **UMPK** wing kits on FAB-250/500/1500/3000. Su-34s often carry **four**. Release **35–50 km** from the front (JAPCC). Original FAB-500 kit range about 60–70 km; newer kits longer | Long War Journal reports FAB-3000 strikes on buildings within about 10 km of the front | Zeus-delivered heavy strikes on buildings near the line. No aircraft visible to blue |

**Losses (CNA, confirmed to March 2023):** Su-34 20 of ~130; Su-25SM(3) 30 of ~120; Ka-52 33 of ~120; Mi-28 11. **Aircraft flying below about 3,000 m, especially orbiting or making repeat passes, were highly vulnerable to MANPADS.**

---

## 5. Red weapons and danger-close house rules

Russian risk-estimate distances aren't published. **House rules** borrowing the nearest US equivalent (from Volume 1 §8.1), plus the area-fire styles above:

| Red weapon | House-rule danger close (m) | Basis |
|---|---|---|
| 30 mm guns (Su-25, Mi-28, Ka-52) | 100 | US 30 mm |
| Kh-25ML / Kh-29 (laser/TV missiles) | 175 / 250 | Maverick / larger warhead (*Analysis*) |
| FAB-250 | 285 | Mk-82 |
| FAB-500 (incl. UMPK) | 390–405 | Mk-83/84 |
| FAB-1500 / FAB-3000 (UMPK) | **600+** | Larger than any US figure in Volume 1 (*Analysis*) |
| S-8 / S-13 rockets, **direct fire** | 270 | 2.75 in from a jet |
| S-8 / S-13 rockets, **lofted** | **500** | Area fire comparable to Grad (*Analysis*) |
| Glide-bomb CEP | treat as **±30–50 m** | SVP-24-class accuracy (*Analysis*) |

**Red rule of thumb:** with no precise sensors and lofted area fire, **red should keep its own troops well back** before calling air. Red CAS is a suppression and destruction tool for targets away from friendlies, not a danger-close tool.

---

## 6. Red ground-based air defense

### 6.1 How it's organized (TRADOC)
Each motorized rifle or tank **brigade** has an anti-aircraft **missile-artillery battalion** and an anti-aircraft **missile battalion**. The missile-artillery battalion has:

| Battery | System | Count |
|---|---|---|
| Missile battery | SA-13 (Strela-10) or SA-24 | 6 launchers |
| Missile-artillery battery | SA-19 (Tunguska) | 6 vehicles |
| MANPADS battery | SA-18 / SA-24 / SA-25 | **27 launchers** |

- The brigade commander **allocates air defense subunits to each maneuver battalion** and to the brigade artillery group, based on his plan.
- TRADOC states the aim plainly: tactical air defense exists to **deny the enemy regular close air support** during the ground battle.
- **Pantsir** is the most widespread Russian short-range system today (RUSI); **Tor-M2 and Pantsir-S2** are the primary SHORAD systems that keep up with maneuver units.
- System ranges and altitudes are in Volume 1 §8.2 (JFIRE tables).
- **[13 Dec] Cross-check against public sources.** TRADOC's 2015 *Worldwide Equipment Guide* (vol 2, air and air defense) lists the same layers for a brigade: a 2S6M1 (Tunguska) short-range gun/missile system, SA-13b / Strela-10 vehicles, and SA-24 (Igla-S) as the man-portable launcher, with SA-16, SA-14 and SA-7b as older ones. It gives the Strela-10M3 (SA-13) a **5,000 m maximum range and 3,500 m maximum altitude, 10 m minimum altitude**, with a battery of six launcher vehicles, and describes Pantsir as a battery of up to six combat vehicles with a 36–38 km search radar. TC 7-100.2 (2011) says a maneuver battalion normally has a MANPADS **platoon**, which may be kept at battalion or split into **squads** and sent down to the companies, and that its leader coordinates with the forward air controller to avoid fratricide. **Not confirmed:** the guide does not show "27 launchers" for a MANPADS battery or an SA-25. Treat the 27 as a planning figure from the earlier source, not a doctrinal count, and don't rely on SA-25 until it is checked. Both OPFOR manuals describe the *training* opposing force that US units fight, not the real Russian order of battle, so the table is a scenario template.

### 6.2 Red AD tactics for your games (*Analysis*, from the sources above)
1. **Layer it.** MANPADS with the forward companies; Strela-10/Tunguska behind the battalion; Tor/Pantsir protecting the brigade's artillery and command post. Blue aircraft that dodge one layer run into the next.
2. **Ambush the run-in.** Put MANPADS teams on the likely approach and egress routes (valleys, roads, the obvious IP), not on the target itself.
3. **Hold fire, then shoot low flyers.** The 2022 lesson: aircraft below ~3,000 m, orbiting or re-attacking, die. Let blue's first pass go if it's high; engage repeat passes and low runs.
4. **Radar discipline.** Radar SAMs stay silent until there's a shot, then move. MANPADS give no warning at all.
5. **Night.** Red MANPADS teams with NVGs shut down blue's night low-level options, as Ukraine's did.

### 6.3 What this means for blue (*Analysis*)
- Expect **MANPADS anywhere near the front line**. Use Volume 2 Part VI: avoid → disrupt → destroy, and keep aircraft high or standoff when the threat line says MANPADS.
- **Repeat passes are where aircraft get shot.** Plan to get the effect in one pass (Volume 2 §9.2).
- A blue JTAC who reports "ZSU-23 last seen 2 km north" in TEFACHR is doing exactly what keeps the A-10 alive.

---

## 7. Red scenarios to add to the training ladder

| Scenario | Red side does | Blue learns |
|---|---|---|
| **Red CAS on coordinates** | Red observer passes the §3 brief; Su-25 bombs a blue strongpoint on coordinates (~30–40 m miss) | Dispersal, overhead cover, how inaccurate coordinate bombing is |
| **Rocket barrage** | Two Ka-52 or Su-25 loft S-8s at a blue platoon area | Area fire suppresses; move out of the beaten zone |
| **Glide-bomb strike** | Zeus drops a FAB-500/1500 equivalent on a building 5–10 km behind the line, no aircraft visible | Don't cluster in obvious buildings |
| **Layered AD vs blue CAS** | MANPADS, a ZSU and a Tor/Pantsir protect a red position | Blue SEAD planning; high/standoff attack; one-pass discipline |

---

## Sources
- US Army, [ATP 7-100.1 *Russian Tactics* (Feb 2024)](https://archive.org/details/atp-7-100.1-russian-tactics-2024); excerpt via [Scribd](https://www.scribd.com/document/713098445/ATP-7-100-1-Russian-Tactics-2024); [TRADOC: integration of UAS into reconnaissance complexes](https://oe.tradoc.army.mil/product/atp-7-100-1-russian-tactics-integration-of-uas-into-russian-reconnaissance-complexes/)
- TRADOC G-2, [Russia: Motorized and Tank Brigade Air Defense Operations](https://g2webcontent.z2.web.core.usgovcloudapi.net/OEE/Russia%20Landing%20Zone/Russia-Motorized-and-Tank-Brigade-Air-Defense-Operations.pdf)
- Justin Bronk / CNA, [*Russian Combat Air Strengths and Limitations* (Apr 2023)](https://www.cna.org/reports/2023/04/Russian-Combat-Air-Strengths-and-Limitations.pdf)
- RUSI, [*Preliminary Lessons in Conventional Warfighting from Russia's Invasion of Ukraine* (2022)](https://static.rusi.org/359-SR-Ukraine-Preliminary-Lessons-Feb-July-2022-web-final.pdf); RUSI, [*Disrupting Russian Air Defence Production*](https://static.rusi.org/rp-disrupting-russian-air-defence-production.pdf)
- JAPCC, [*Countering Russia's Glide Bomb Warfare in Ukraine*](https://www.japcc.org/?p=19103)
- Long War Journal, [FAB-3000 glide bomb analysis](https://www.longwarjournal.org/?p=121857) and [longer-range bombs (Oct 2025)](https://www.longwarjournal.org/archives/2025/10/russia-deploys-new-longer-range-bombs-in-war-against-ukraine.php)
- [SVP-24 (Wikipedia)](https://en.wikipedia.org/wiki/SVP-24); [Ratnik / Strelets (Wikipedia)](https://en.wikipedia.org/wiki/Ratnik_(program))
- EurAsian Times, [Su-25s with EW pods (RuMoD quote on forward air controller)](https://www.eurasiantimes.com/russias-su-25-frogfoot-jets-now-fly-with-electronic/)

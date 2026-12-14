# Training Sources Review

*Volume 12 of the Arma 3 fires set. Written 13 Dec 2026. Which outside sources are worth adding to the set, which ones I checked, and what changed because of them. The Advanced Tactics video (Volume 9 §22) was the first of these; this is the second batch.*

---

## 1. How sources are ranked

| Tier | What | How it's used |
|---|---|---|
| **1** | Official doctrine marked "approved for public release" (ATP, TC, MCRP, JP) | Can change a procedure in the volumes |
| **2** | Official training-support publications (training circulars about running ranges and facilities) | Shapes how you train, not what you do in a fight |
| **3** | Instructor videos and books by former service members | Checked line by line against tier 1. Agreements are noted; differences are kept only when labelled as a variation |
| **4** | Game forums, wikis, mod docs | Only for how Arma, ACE or DCS behave, never for real tactics |

Everything below is tier 1 or 2 and public. Nothing here is distribution-limited, so unlike JFIRE and the A-10 manuals, this volume is fine to share with your buddy.

---

## 2. What I read and what changed

### 2.1 TC 90-1, *Training for Urban Operations* (2002) — tier 2, **read (Chapter 3)**

The Army's guide to running urban training facilities. Chapter 3 is about the shoot house: an eight-room, single-level building with a catwalk and video capture for after-action reviews. A crane swaps doorways and panels for solid walls so the unit can change the scenario. It isn't built for live frag grenades or anything heavier than small arms.

Its training approach:
- **Crawl, walk, run**, with harder conditions added as skill improves: limited visibility, then live fire.
- **Crawl** = one room, controlled pairs, **target discrimination**. **Walk** = several rooms, force-on-force, **with noncombatants**. **Run** = several rooms, a hallway and breaches.
- **Train individuals before collectives**, and start with the less difficult tasks.
- After each run, an **AAR** with the video.
- It sets **no hit counts, time limits or pass/fail numbers** of its own. It points to the unit's mission training plans for those.

**What this changed:**
- The randomized kill house already does most of this: the layout changes every run, civilians appear from difficulty 1, and the debrief is a picture of your path. That's a check that the design was on the right track, not a change.
- **New: a crawl-walk-run routine for the kill house** (§3 below and the kill house README).
- **No change to the point values.** TC 90-1 doesn't give any, so CQB-18's house values stay as they are, and they're still labelled house rules.

### 2.2 TC 3-21.76, *Ranger Handbook* (19 Sep 2025) — tier 1, **read in full 13 Dec**

You supplied the 2025 edition (380 pages, public release). Checked against Volumes 7 and 9. Four changes went in:
- **Drill names.** The handbook uses task codes (07-SQD-D9501 React to Direct Fire Contact, D9502 React to Ambush, D9505 Break Contact, D9509 Enter and Clear a Room), not "Battle Drill N". Older sources number room clearing 5 or 6; both volumes now say so.
- **React to contact** fires *while* moving to cover. The "3 D's" are not in the handbook; they come from the Fort Campbell slides, and the text now says that.
- **Near ambush** uses **smoke** only, then the kill-zone element assaults through. Volume 7 had quoted frag and concussion from an older edition. The ≤35 m "hand-grenade range" is a Fort Campbell number, not the handbook's.
- **Break contact** adds: keep the first move within small-arms range, and **change direction** afterwards to deny the enemy indirect fire.
Also confirmed unchanged: rush and crawl timings, LACE and SALUTE, and "FRAG OUT / STUN OUT". New: the handbook now forbids cooking off or milking a grenade.

### 2.3 ATP 3-06 / MCTP 12-10B, *Urban Operations* (July 2022) — tier 1, **read 13 Dec (CAS parts)**

The joint Army and Marine urban doctrine, public. It says more about planning a town fight than about one man clearing a room. Used for Volume 9 §18 and Ladder J8: collateral damage can rule out CAS, and near-vertical impact angles, bomb burial and delayed fuzes keep blast inside buildings.

### 2.3a FM 3-06.11, *Combined Arms Operations in Urban Terrain* (2002), MCWP 3-35.3 (1998), TBS handouts — tier 1, **read 13 Dec**

FM 3-06.11 (644 pages) confirmed the three CQB principles and the clearing and hallway techniques in Volume 9, and **corrected one thing: breaching has four methods (mechanical, ballistic, explosive, thermal), not three.** Its §7-13 CAS material is now in Volume 9 §18: A-10 30 mm penetrates masonry better than 20 mm, high-dive versus retarded low-dive trade-offs, laser problems on glass and metal, and the need to mark friendly positions when only one building separates you. MCWP 3-35.3 and the Marine TBS handouts confirm the door-exposure cautions. The Army *Battle Drill 5* handout confirms the older numbering.

### 2.3c ATP 3-04.1, *Aviation Tactical Employment* (13 Apr 2016) — tier 1, **read 13 Dec (CAS and fires parts)**

Public release, 330 pages. It reproduces the Army aviation **check-in brief**, the **5-Line** call for fire and the **TPM-R** brief from ATP 3-09.32, the list of ways to mark friendly units, and the definition of danger close as inside the 0.1 percent PI distance with the commander accepting risk by passing initials. Also covers JAAT, the three types of terminal attack control, and the note that high attacks help follow targets through urban areas and cut laser error but expose the aircraft to IR and RF missiles. These are now in Solo JTAC SOP §6 and §8 with a public source. Unlike JFIRE, this one can go in the public repo.

### 2.3d ATP 1-02.1, *Multi-Service Brevity Codes* (25 Apr 2025) — tier 1, **read 13 Dec (ground-air words)**

Public release, 88 pages. Confirms every word the night and CAS volumes use: SPARKLE, SNAKE, MATCH SPARKLE, LASER ON / LASING, CLEARED HOT, VISUAL, BLIND, NO JOY, TALLY, ABORT, BUDDY LASE, SPLASH (5 seconds before impact, called to the observer). Adds BUZZSAW and FLASHLIGHT as marking words. It has **no strobe word** and no "danger close" entry; those stay in the remarks line of the call. This is the public source for the brevity tables, so the private JFIRE is no longer the only backing.

### 2.3f Checked 21:50, second batch (about 40 files)

- **JP 3-09.1 *Laser Designation Operations* (1999): matches.** 20° safety zone (±10° of the target-to-designator line), best attack 10 to 45° either side, laser-target line passed in degrees magnetic, and a helicopter exclusion zone around the designator. No change to the SOP or Volume 1.
- **TC 3-22.9 *Rifle and Carbine* (2016): one addition** to Volume 7 §5 (25 m zero, confirm to 300 m; sight alignment, sight picture, trigger control).
- **OPFOR (WEG 2015 vol 2, TC 7-100.2, FM 7-100.1): one caveat** added to the OPFOR volume. The brigade air-defense layers match; "27 launchers" and SA-25 are not in the guide.
- **Not mined, no change expected:** FM 3-21.8 (2007), ATP 3-21.10 (read only for ATP 3-21.8's own text), TC 3-21.8, FM 3-22.9, FM 6-20-40, FM 3-25.26, STP 21-1-SMCT, STP 7-11B24, FM 21-60, FM 6-30, ATP 3-09.42, ATP 3-94.2, JP 3-09 (2010), AFDP 3-52 and the CALL airspace paper. They overlap what the volumes already cite. If you want a specific one checked line by line, say which.
- **Corrected 21:30:** the Arctic manual ATP 3-90.96 / MCTP 12-10E (2025) **is** relevant, for cold-weather missions, and is now Volume 13 (*Cold Weather Operations*) together with TRADOC Reg 350-29 (cold injury). The file I called a "litigation exhibit" is a full copy of **ATP 3-21.8, Infantry Rifle Platoon and Squad** (approved for public release, filed as an exhibit), and it is now a source: its appendix E confirms Battle Drill 6 is Enter and Clear a Room (07-SQD-D9509), Battle Drill 5 is Knock Out a Bunker, and hand-grenade range is about 35 m.
- **Not relevant:** FM 34-52 and FM 2-22.3 (interrogation and HUMINT), FM 3-28 (civil support), medical evacuation ATP 4-02.2, AR 95-1, TC 3-04.11, and the AH-64A and OH-58 maintenance manuals.
- **Distribution:** **FM 100-2-1 (1984) is limited to US Government agencies and the AH-64D aircrew training manual (draft TC 3-04.42) is DoD only.** Neither is used, and nothing from them goes in either repo. FM 101-20 (1981) has no marking. The rest show "approved for public release".

### 2.3g Checked 22:00, third batch (blue weapons, 21 files)

Distribution checked on every file. Used for Volume 14 (*Ground Weapons for the Solo JTAC*).

- **Public release, used:** TC 3-22.240 Medium Machine Gun (2017), FM 3-22.68 (2006), TC 3-22.50 M2 (2017), FM 3-22.27 MK 19 (2003), TM 3-22.31 40-mm Grenade Launchers (2010, C1), TM 3-23.25 Shoulder-Launched Munitions (2010), TC 3-23.30 Grenades and Pyrotechnic Signals (2013), FM 20-32 Mine/Countermine (C1–C4), ATP 3-21.9 Stryker Rifle Platoon and Squad (Jun 2025). The file named "javelin ... engineering manual" is FM 3-22.37 (public).
- **Public release, not needed this time:** FM 23-14 M249 AR (1994; cover marking checked visually), TC 3-20.40 (2019), FM 7-8 (1992), Army M16/M4 service manual, AR 385-63/MCO 3570.1D Range Safety (23 May 2025; no restriction statement, which is normal for Army regulations).
- **Distribution C, private only, not quoted:** TM 9-1005-313-10 (M240), TM 9-1005-347-10 (M2A1, 2011), TM 9-1005-319-10 (M16/M4, 2010).
- **No marking found:** TM 9-1010-221-10 (M203, 1984 reprint). Not used; TM 3-22.31 Table D-1 gives the same M203 data from a public source.
- **Commercial:** THULS leader's handbook (© M-I-R, 2009). Cross-check only; nothing copied.
- **Findings:** ATP 3-21.8 Table D-1 and Tables D-8/D-9 lost column headers in extraction. SLM columns matched against FM 3-21.8 Table B-1; M3 MAAWS figures left out pending TC 3-22.84. No source in the set covers the XM7/XM250, the red squad weapon mix (TC 7-100.4), or red hand grenades.

### 2.3e Supplied 21:19, identified but not yet read

- **Fires:** JP 3-09.1 Laser Designation Operations (1999), JP 3-09 Joint Fire Support (2006), FM 6-30 observed fire, ATP 3-09.42 Fire Support for the BCT (2016), MCWP 3-16, ATP 3-94.2, FM 6-20-40, airspace control AFDP 3-52.
- **Infantry:** TC 3-21.8 platoon collective tasks (2013), ATP 3-21.8 platoon (2018), FM 3-21.8, FM 3-22.9 and TC 3-22.9 rifle, FM 21-60 visual signals, rotc FM 3-25.26 land nav, STP 21-1-SMCT, STP 7-11B24, FM 3-28.
- **Threat:** TRADOC Worldwide Equipment Guide 2015 vols 1 and 2, FM 7-100.1 OPFOR operations (2004), FM 100-2-1 and 100-2-3 (Soviet Army).
- **Equipment:** TM 1-1520-236-10 (AH-1F), TM 9-1260-479-30 (laser designator AN/PAQ-1), TM 11-5855-239-23 and 246-10 (metascope, IR viewer), TM 9-1010-221-10 (M203), TM 11-5820-890-10-1 (AN/PRC-119A), TM 55-1520-234-23-1 (AH-1S maintenance).
- **Marginal:** MIL-HDBK-1222G, 828A and 828B, TC 3-04.11, TC 3-04.4, AR 95-1, TC 3-04.93, ATP 4-02.2, MCTP 12-10E and 13-10L, aviation life support.

All of the ones I opened carry "approved for public release" markings, except that I could not find a marking on the two night-vision TMs.

### 2.3b Supplied 13 Dec, read for the fires set but not used in the volumes

- **FM 3-09.21** (Field Artillery Battalion TTP, 2001), **EXOP Oct 2018** (NTC exercise procedures), **DAFMAN 31-131** (small-arms qualification), **NAVMC 3500.61** (Marine Corps Security Force T&R), SAMS monograph *Building a Better Trojan Horse*: extracted; relevant only at the edges (fires coordination terms, training-event structure). Nothing in them changes a volume.
- **Also in the folder, not used:** DA7 Eurofighter flight manual (marked NATO RESTRICTED, so I did not read it for the repos), CNAF M-3710.7 NATOPS general instructions, TM 9-2350-222-10-2 (M728 combat engineer vehicle), SR-71 manual. None bear on the JTAC or CQB work.
- **Helicopter manuals** (Mi-24 CWAM POH, CH-47D, UH-60AL, Apache Longbow): extracted; these are aircraft operating manuals. The Mi-24 and Apache are the useful ones, for the OPFOR volume and for helicopter CAS. **Not yet mined**; marked as the next step. Handling follows their distribution markings; they are not committed to either repo.

### 2.4 ATP 3-06.1 / AFTTP 3-2.29, *Aviation Urban Operations* (Feb 2022) — tier 1, **identified, couldn't read tonight**

The multi-service book on aircraft over cities, public release. It's the best single source for the urban CAS level (J8) and for the pilot's side of a town talk-on. The fetch failed tonight. **Next on the list.**

### 2.5 MCRP 12-10B.1, *Military Operations on Urbanized Terrain* (2016, change 1 in 2018) — tier 1, **identified, not read**

The Marine MOUT manual, the successor to MCWP 3-35.3. It's probably the "Marine manual" Volume 9 refers to for stairwells and hallways. **Read it to confirm Volume 9 §11–12** (hallway formations, stairwell technique).

### 2.6 TC 3-20.40, *Training and Qualification — Individual Weapons* (2019) — tier 1, **identified, not read**

The Army's rifle and pistol training manual. Its zeroing, grouping and qualification courses would turn Volume 7 §5 (shooting fundamentals) into drills with real standards. Lower priority: Arma's shooting model is the limit there, not the doctrine.

---

## 3. Kill house routine (from TC 90-1's crawl, walk, run)

The kill house can pick your difficulty by itself (`--difficulty auto`). This routine sits on top of that, the way TC 90-1 builds up a unit:

| Phase | Kill house setting | Rules for you | Move on when |
|---|---|---|---|
| **Crawl** | Difficulty 0–1. **Open `floorplan.svg` first** | Walk, don't run. Say every action aloud ("pie left", "hard corner", "clear"). Pause the game to think whenever you want | 3 Q in a row at difficulty 1 |
| **Walk** | Difficulty 2–3. **No floor plan** | Normal speed. Civilians in play: positive ID every time. Call GLASS out loud as well as on the key | 3 Q in a row at difficulty 3 |
| **Run** | `--difficulty auto --focus auto`, no floor plan | Full speed. Then add the harder conditions one at a time: **night with NVGs**, then **wounded at start** (give yourself an ACE wound before you go in), then **low ammo** (two magazines) | You hold Q at difficulty 4+ under each condition |

**After every run (the AAR):**
1. Open `debrief.svg` before anything else. Find every orange (doorway) and blue (glass) mark and say what you were doing there.
2. Watch your recording of the worst room.
3. Write down one "keep doing" and one "fix". Run the next house with only the fix in mind.
4. Once a week, `killhouse_score.py --trend` to see which skill is lagging.

TC 90-1 trains individuals before collectives. For you that means **solo runs first, then two-man runs** with your second troop (CQB-13, CQB-17) only once you're in the walk phase.

---

## 4. Adding a source

When you find a video, book or manual you want in the set:
1. **Video:** paste the transcript (on YouTube, *Show transcript* under the description). A summary from a transcript site works but loses detail, as with the Advanced Tactics video.
2. **PDF:** attach it, or give me the link.
3. I check each point against the tier 1 sources and mark it **matches doctrine**, **reasonable variation** or **doctrine says don't**. Only the first two go into the volumes, with the source named.
4. New drills go into the graded programs; new terms go into the drills app.

---

## 5. Sources

- US Army, TC 90-1 *Training for Urban Operations* (2002), approved for public release: https://apps.dtic.mil/sti/pdfs/ADA551168.pdf
- US Army, TC 3-21.76 *Ranger Handbook* (19 Sep 2025), approved for public release; the copy you supplied was read in full. The April 2017 edition (https://irp.fas.org/doddir/army/tc3-21-76.pdf) is the older one.
- US Army, ATP 3-04.1 *Aviation Tactical Employment* (13 Apr 2016), approved for public release; the copy you supplied was read for its fires and CAS sections.
- US Army, FM 3-06.11 *Combined Arms Operations in Urban Terrain* (Feb 2002); USMC MCWP 3-35.3 (1998); Marine Corps Basic School handouts on urban operations; all public release.
- US Army / USMC, ATP 3-06 / MCTP 12-10B *Urban Operations* (July 2022), approved for public release: https://irp.fas.org/doddir/army/atp3_06.pdf
- ALSA, ATP 3-06.1 / MCRP 3-20.4 / NTTP 3-01.04 / AFTTP 3-2.29 *Aviation Urban Operations* (Feb 2022), approved for public release: https://www.alsa.mil/mttps/auo/
- USMC, MCRP 12-10B.1 *Military Operations on Urbanized Terrain* (2016, change 1 2018), Distribution A: https://www.marines.mil/News/Publications/MCPEL/Electronic-Library-Display/Article/900535/mcrp-12-10b1/
- US Army, TC 3-20.40 *Training and Qualification — Individual Weapons* (July 2019), on the Army Publishing Directorate site.

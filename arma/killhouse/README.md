# Randomized kill house

A new single-story shoot house every run, built in Arma from a generated plan, with AI hostiles and civilians, automatic scoring, a floor-plan debrief and skill tracking that picks your next difficulty. It pairs with Volume 9 (CQB and Urban Combat), drills CQB-16 to CQB-18, and Tier 3 of the Training Ladder.

No Zeus, no second person. Works without the DCS bridge.

## What changes every run

| | Difficulty 0 | 2 | 3 | 5 |
|---|---|---|---|---|
| Size | ~15 × 10 m | ~20 × 15 m | ~23 × 18 m | ~29 × 22 m |
| Corridor | straight | L | T | cross |
| Rooms (incl. closets) | 4–6 | 9–13 | 12–18 | 16–23 |
| Closets | 0 | 1 | 1–2 | 2–3 |
| Glass panels facing a door | 0 | 1 | 1–2 | 2–3 |
| Dead man's corners | 0 | 0–1 | 1 | 2 |
| Hostiles / civilians | 2–3 / 0 | 4–6 / 1–2 | 5–8 / 2–3 | 8–12 / 3–4 |
| Hostiles that roam once they hear shots | 0 | 0 | 1 | 3 |
| Civilians in the same room as hostiles | no | no | yes | yes |
| AI skill | 0.20 | 0.40 | 0.50 | 0.70 |

Some rooms open only off other rooms (difficulty 2+), and some rooms have two doors (loops), so you can be flanked. Hostiles prefer **hard corners** (beside the door wall, off the door's line), which is where Volume 9 says they'll be.

**Glass** is a see-through panel on the far wall of a room, placed so you see it the moment you're in the door (your definition from the Advanced Tactics video). Arma has no bulletproof glass panel, so it's a window: whoever's on the other side can see and shoot you.

**Dead man's corner** (also your definition): a dead-end room's far corner, with a hostile still covering the only way out. Hiding there while he's alive costs points.

## Every run

```
cd tools
python3 killhouse_gen.py --difficulty 2                    # random seed
python3 killhouse_gen.py --difficulty auto --focus auto    # follows your history (below)
python3 killhouse_gen.py --difficulty 3 --seed 1234        # replay a house
```

It prints a folder under `missions/killhouse/`:

| File | Who looks |
|---|---|
| `kh_layout.sqf` | Arma |
| `layout.json` | the scorer |
| `floorplan.svg` | **You, if you want a briefing.** Walls, doors and glass only. Real teams often get a floor plan; skip it for an unknown building |
| `answer_key.svg` | **Don't open before the run.** Every hostile and civilian |

Then in Arma:
1. Copy `kh_layout.sqf` over `killhouse\kh_layout.sqf` in your mission.
2. Debug console (local exec), or a trigger / addAction you set up once:
   ```sqf
   call compile preprocessFileLineNumbers "killhouse\kh_layout.sqf";
   [KH_LAYOUT] execVM "killhouse\kh_run.sqf";
   ```
3. You're placed outside the entry, facing in. Go.
4. Press **Ctrl+G** the moment you see glass (and say "GLASS"). **Ctrl+L** logs "last man". **Ctrl+End** ends the run early.
5. The run ends when every hostile is dead and you walk back out of the entry, or you die, or 3 × par runs out.

Score it:
```
python3 killhouse_score.py "<path to your .rpt>" --layout ../missions/killhouse/kh_d2_1234/layout.json
```
The RPT is in `%LOCALAPPDATA%\Arma 3\` (newest `Arma3_x64_*.rpt`). It writes `debrief.md` and `debrief.svg` (your path drawn on the plan, with every mistake marked) next to the layout, and adds a row to `scores/killhouse_history.csv`.

```
python3 killhouse_score.py --trend     # last 10 runs, skill averages, and what to run next
```

## How to train with it

Volume 12 (Training Sources Review) §3 sets a **crawl, walk, run** routine taken from the Army's shoot-house training guide (TC 90-1): difficulty 0–1 with the floor plan open, then 2–3 without it, then auto with night, wounded-start and low-ammo conditions added one at a time. Do an AAR on the debrief picture after every run.

## One-time setup

1. Copy this `killhouse` folder into your mission folder.
2. Put a marker named **`kh_origin`** on flat, open ground. Marker position = the house's SW corner; marker direction = the house's "north". Without it, the house builds 40 m in front of you.
3. Leave about 35 × 30 m clear for difficulty 5.
4. CBA (comes with ACE3) gives you the keybinds. Without CBA you get scroll-wheel actions instead.

## Scoring (house rules, matching CQB-18)

Start at 100 and take points off:

| Mistake | Points |
|---|---|
| Funnel stop: more than 1.5 s in a doorway | −10 each |
| GLASS not called within 4 s of seeing it | −10 each |
| Ended up in a dead man's corner while its exit is covered | −10 each corner |
| Civilian hit | −50 each |
| Hit taken | −10 each |
| Room never entered | −10 each |
| Hostile left alive (run ended without dying) | −10 each |
| Over par | −1 per 2 s, max −20 |
| Dying | score 0 |

The first four match CQB-18 in Volume 9. The rest are kill house extras. CQB-18 also takes points for muzzle across a doorway, no "last man" and doors left open; the kill house can't see your muzzle and has no doors yet, so those stay with the replay.

**Grade:** Q ≥ 80, Q− 60–79, U below 60. A civilian killed or dying is always U (Safety, Training Ladder §1.1).

**Par** = 10 s + 7 s per room + 3 s per hostile. Tighten it once you're passing easily.

## Skill tracking and adaptive difficulty

Every run scores six skills from 0 to 100: **speed** (time against par), **funnel** (doorway discipline), **pid** (civilians), **survival** (hits), **thoroughness** (rooms and hostiles missed), **awareness** (glass and dead man's corners).

`--difficulty auto` reads your history:
- **Move up** after 3 Q in a row at your current difficulty.
- **Move down** after 2 U in your last 3 at that difficulty.
- Otherwise stay.

`--focus auto` takes your weakest skill over the last 5 runs (if it's under 75) and builds houses that test it:

| Weak skill | The house gets |
|---|---|
| funnel | more doors, loops and rooms off rooms |
| pid | more civilians, mixed in with hostiles |
| awareness | more glass and dead man's corners |
| survival | more hostiles, more of them roaming |
| thoroughness | more closets and rooms off rooms |
| speed | a bigger house with fewer hostiles |

## First-run checks (untested in game)

Written while your PC was away. On the first run check:
- **Wall panels.** `kh_classes.sqf` picks the first class that exists and prints its choice. You want panels taller than you that AI can't see through. If they're turned the wrong way, swap the 0/90 on the `_alongX` line in `kh_run.sqf`.
- **Gaps between panels.** Panels are spaced by their measured length; if you see slivers of light at the joins, lower the `- 0.05` in the `_n` line to `- 0.3` so more panels overlap.
- **The `Hit` event fires with ACE medical** for you and for civilians. If HIT or CIVHIT lines never show up in the RPT, tell me and I'll switch to ACE's wound event.
- **Roamers** actually come looking once shots are fired.
- **Your path lines up with the plan.** In `debrief.svg` the purple path should run through doors, not walls. If it's mirrored or rotated, the frame maths in `kh_run.sqf` needs a sign flip.

## Not in this version
- Multi-story houses (stairs). The generator is single-story; Volume 9's stairwell drills still need an Eden building.
- Real doors to open and close (CQB-16 door discipline). Doorways are open gaps.
- Night. Run it at night with NVGs by setting the mission time; scoring doesn't change.

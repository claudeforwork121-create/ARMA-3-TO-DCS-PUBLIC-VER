"""Tests for the randomized kill house: generator, scorer, history and adaptive difficulty.

    cd tools && python3 -m unittest test_killhouse -v
"""
import csv
import json
import os
import shutil
import tempfile
import unittest
import xml.etree.ElementTree as ET
from collections import deque

import killhouse_gen as G
import killhouse_score as S


# ----------------------------------------------------------------------------- a fake player

def synth_events(layout, *, funnel_door=None, hit=False, civ_hit=False, glass_call=True,
                 skip_region=None, die=False, speed=2.5, kill_all=True, dmc_wait=0.0):
    """Walk the house room by room (BFS over cells through doors), killing everyone found.

    Returns RPT lines like kh_run.sqf writes. Options inject the mistakes the scorer must catch.
    """
    c = layout["cell"]
    cell_reg = {tuple(cc): r["id"] for r in layout["regions"] for cc in r["cells"]}
    door_edges = {}
    for d in layout["doors"]:
        a, b = tuple(d["edge"][0]), tuple(d["edge"][1])
        door_edges[(a, b)] = d
        door_edges[(b, a)] = d

    def nbrs(cell):
        x, y = cell
        for n in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if n not in cell_reg:
                continue
            if cell_reg[n] == cell_reg[cell] or (cell, n) in door_edges:
                if skip_region is not None and cell_reg[n] == skip_region:
                    continue
                yield n

    start = tuple(layout["entry"]["cell"])
    # Visit order: DFS over regions so we go room to room.
    path_cells = [start]
    seen = {start}
    stack = [start]
    while stack:
        cur = stack[-1]
        nxt = next((n for n in nbrs(cur) if n not in seen), None)
        if nxt is None:
            stack.pop()
            if stack:
                path_cells.append(stack[-1])
            continue
        seen.add(nxt)
        stack.append(nxt)
        path_cells.append(nxt)

    lines = []
    t = 0.0

    def log(ev, **kv):
        lines.append("13:00:00 [KH]|%.2f|%s|%s" % (t, ev, ";".join("%s=%s" % kv_ for kv_ in kv.items())))

    log("START", seed=layout["seed"], difficulty=layout["difficulty"], par=layout["par_s"])
    people_by_cell = {tuple(p["cell"]): p for p in layout["people"]}
    seen_regions = set()
    dmc_cells = {tuple(cc) for dm in layout["dmc"] for cc in dm["cells"]}
    prev = None
    for cell in path_cells:
        x, y = (cell[0] + 0.5) * c, (cell[1] + 0.5) * c
        if prev is not None and (prev, cell) in door_edges:
            d = door_edges[(prev, cell)]
            log("DOOR_IN", door=d["id"], x="%.2f" % x, y="%.2f" % y)
            if glass_call and any(g["facing_door"] == d["id"] for g in layout["glass"]):
                t += 0.5
                log("CALL", what="GLASS")
            stay = 2.4 if funnel_door == d["id"] else 0.4
            t += stay
            log("DOOR_OUT", door=d["id"], dur="%.2f" % stay)
        r = cell_reg[cell]
        if r != 0 and r not in seen_regions:
            seen_regions.add(r)
            log("ROOM", region=r)
        log("POS", x="%.2f" % x, y="%.2f" % y)
        if cell in dmc_cells and dmc_wait:
            t += dmc_wait
            log("POS", x="%.2f" % x, y="%.2f" % y)
        # deal with anyone in this cell or the region
        for p in layout["people"]:
            if p["region"] == r and p["id"] not in [int(l.split("id=")[1].split(";")[0]) for l in lines if "|KILL|" in l]:
                if p["side"] == "EAST" and kill_all:
                    log("KILL", id=p["id"], side="EAST", by="player")
                elif p["side"] == "CIV" and civ_hit:
                    log("CIVHIT", id=p["id"])
                    civ_hit = False
        if hit and r != 0:
            log("HIT", x="%.2f" % x, y="%.2f" % y, dmg="0.30")
            hit = False
        if die and r != 0 and len(seen_regions) > 2:
            log("DIED", x="%.2f" % x, y="%.2f" % y)
            log("END", reason="died")
            return lines
        t += c / speed
        prev = cell
    log("END", reason="clear")
    return lines


class GeneratorTest(unittest.TestCase):
    def test_every_difficulty_many_seeds_valid(self):
        for d in range(6):
            for seed in range(1, 41):
                L = G.generate(d, seed)
                self.assertTrue(G.validate(L))

    def test_deterministic(self):
        a = G.generate(3, 4242)
        b = G.generate(3, 4242)
        self.assertEqual(json.dumps(a, sort_keys=True), json.dumps(b, sort_keys=True))
        c = G.generate(3, 4243)
        self.assertNotEqual(json.dumps(a["walls"]), json.dumps(c["walls"]))

    def test_difficulty_targets(self):
        for d, p in G.DIFFICULTY.items():
            for seed in range(1, 31):
                L = G.generate(d, seed)
                closets = sum(1 for r in L["regions"] if r["kind"] == "closet")
                host = sum(1 for q in L["people"] if q["side"] == "EAST")
                civ = sum(1 for q in L["people"] if q["side"] == "CIV")
                self.assertLessEqual(closets, p["closets"][1])
                self.assertLessEqual(len(L["glass"]), p["glass"][1])
                self.assertLessEqual(len(L["dmc"]), p["dmc"][1])
                self.assertGreaterEqual(host, p["hostiles"][0])
                self.assertLessEqual(civ, p["civs"][1])
                self.assertEqual(L["corridor"], p["corridor"])

    def test_harder_is_bigger(self):
        def avg_rooms(d):
            return sum(sum(1 for r in G.generate(d, s)["regions"] if r["kind"] != "corridor") for s in range(1, 21)) / 20
        self.assertLess(avg_rooms(0), avg_rooms(2))
        self.assertLess(avg_rooms(2), avg_rooms(5))

    def test_nobody_in_dead_mans_corner_and_guard_on_exit(self):
        for d in (3, 4, 5):
            for seed in range(1, 31):
                L = G.generate(d, seed)
                dmc = {tuple(c) for x in L["dmc"] for c in x["cells"]}
                for p in L["people"]:
                    self.assertNotIn(tuple(p["cell"]), dmc)
                for x in L["dmc"]:
                    guards = [p for p in L["people"] if p["side"] == "EAST" and p["region"] == x["exit_to"]]
                    self.assertTrue(guards, "dead man's corner with an unguarded exit (d%d s%d)" % (d, seed))

    def test_glass_faces_a_real_door(self):
        for seed in range(1, 31):
            L = G.generate(4, seed)
            ids = {d["id"] for d in L["doors"]}
            for g in L["glass"]:
                self.assertIn(g["facing_door"], ids)

    def test_civilians_kept_out_of_hostile_rooms_when_not_mixed(self):
        for seed in range(1, 31):
            L = G.generate(2, seed)
            hr = {p["region"] for p in L["people"] if p["side"] == "EAST"}
            for p in L["people"]:
                if p["side"] == "CIV":
                    self.assertNotIn(p["region"], hr)

    def test_focus_changes_the_house(self):
        base = [G.generate(2, s) for s in range(1, 21)]
        pid = [G.generate(2, s, "pid") for s in range(1, 21)]
        civ = lambda Ls: sum(sum(1 for p in L["people"] if p["side"] == "CIV") for L in Ls)
        self.assertGreater(civ(pid), civ(base))
        aw = [G.generate(2, s, "awareness") for s in range(1, 21)]
        self.assertGreaterEqual(sum(len(L["glass"]) for L in aw), sum(len(L["glass"]) for L in base))

    def test_outputs_written_and_parse(self):
        tmp = tempfile.mkdtemp()
        try:
            L = G.generate(3, 77)
            folder = G.write_outputs(L, tmp)
            for f in ("layout.json", "kh_layout.sqf", "floorplan.svg", "answer_key.svg"):
                self.assertTrue(os.path.exists(os.path.join(folder, f)))
            ET.parse(os.path.join(folder, "answer_key.svg"))
            sqf = open(os.path.join(folder, "kh_layout.sqf")).read()
            self.assertEqual(sqf.count("["), sqf.count("]"))
            self.assertIn("KH_LAYOUT = createHashMapFromArray", sqf)
            self.assertNotIn("None", sqf)
            # floor plan must not give away where people are
            self.assertNotIn("#c0392b\"/>", open(os.path.join(folder, "floorplan.svg")).read().replace("fill-opacity", ""))
        finally:
            shutil.rmtree(tmp)

    def test_cli(self):
        tmp = tempfile.mkdtemp()
        try:
            self.assertEqual(G.main(["--difficulty", "1", "--seed", "5", "--out", tmp]), 0)
            self.assertTrue(os.path.isdir(os.path.join(tmp, "kh_d1_5")))
        finally:
            shutil.rmtree(tmp)


class ScoreTest(unittest.TestCase):
    def setUp(self):
        self.L = G.generate(3, 7)

    def score(self, **kw):
        ev = S.parse(synth_events(self.L, **kw), self.L["seed"])
        return S.score_run(ev, self.L)

    def test_clean_run_is_Q(self):
        r = self.score()
        self.assertEqual(r["rooms_entered"], r["rooms"], r["missed_rooms"])

    def test_garbled_lines_are_skipped(self):
        lines = synth_events(self.L)
        lines.insert(len(lines) // 2, ' 12:00:00 "[KH]|9.0|POS|x=abc;y=1"')
        lines.insert(len(lines) // 2, ' 12:00:00 "[KH]|9.5|POS|y=1"')
        lines.insert(len(lines) // 2, ' 12:00:00 "[KH]|9.6|KILL|id="')
        lines.insert(len(lines) // 2, ' 12:00:00 "[KH]|9.7|ROOM|region=r2"')
        r = S.score_run(S.parse(lines, self.L["seed"]), self.L)
        self.assertEqual(r["grade"], "Q", r["off"])
        self.assertEqual(r["hostiles_killed"], r["hostiles"])
        self.assertEqual(r["funnels"], [])
        self.assertEqual(r["glass_missed"], [])
        self.assertEqual(r["grade"], "Q", r["off"])

    def test_funnel_stop_caught(self):
        d = self.L["doors"][0]["id"]
        r = self.score(funnel_door=d)
        # the walker goes in and back out through that door: one stop each way
        self.assertGreaterEqual(len(r["funnels"]), 1)
        self.assertTrue(all(f["door"] == str(d) for f in r["funnels"]))
        self.assertEqual(r["skills"]["funnel"], 100 - 25 * len(r["funnels"]))

    def test_civilian_hit_and_killed(self):
        r = self.score(civ_hit=True)
        self.assertEqual(len(r["civ_hit"]), 1)
        self.assertEqual(r["skills"]["pid"], 40)
        civ = next(p for p in self.L["people"] if p["side"] == "CIV")
        lines = synth_events(self.L) [:-1] + ["[KH]|99.00|KILL|id=%d;side=CIV;by=player" % civ["id"], "[KH]|100.00|END|reason=clear"]
        r2 = S.score_run(S.parse(lines), self.L)
        self.assertEqual(r2["grade"], "U")

    def test_glass_not_called(self):
        if not self.L["glass"]:
            self.skipTest("no glass in this seed")
        r = self.score(glass_call=False)
        self.assertGreaterEqual(len(r["glass_missed"]), 1)
        self.assertLess(r["skills"]["awareness"], 100)

    def test_dead_mans_corner_time(self):
        if not self.L["dmc"]:
            self.skipTest("no DMC in this seed")
        # Stand in the corner before the guard outside is dead: kill nobody.
        r = self.score(kill_all=False, dmc_wait=4.0)
        self.assertGreater(r["dmc_s"], 0)

    def test_death_is_U_and_zero(self):
        r = self.score(die=True)
        self.assertTrue(r["died"])
        self.assertEqual(r["score"], 0)
        self.assertEqual(r["grade"], "U")
        self.assertEqual(r["skills"]["survival"], 0)

    def test_skipped_room(self):
        room = next(x["id"] for x in self.L["regions"] if x["kind"] == "closet") \
            if any(x["kind"] == "closet" for x in self.L["regions"]) else None
        if room is None:
            self.skipTest("no closet")
        r = self.score(skip_region=room)
        self.assertIn(room, r["missed_rooms"])

    def test_slow_run_loses_speed(self):
        fast = self.score(speed=3.0)
        slow = self.score(speed=0.3)
        self.assertGreater(fast["skills"]["speed"], slow["skills"]["speed"])

    def test_picks_run_by_seed(self):
        other = G.generate(1, 555)
        lines = synth_events(other) + synth_events(self.L) + synth_events(other)
        ev = S.parse(lines, self.L["seed"])
        self.assertEqual(ev[0]["seed"], str(self.L["seed"]))

    def test_debrief_files(self):
        tmp = tempfile.mkdtemp()
        try:
            folder = G.write_outputs(self.L, tmp)
            rpt = os.path.join(tmp, "arma.rpt")
            with open(rpt, "w") as f:
                f.write("\n".join(synth_events(self.L, funnel_door=self.L["doors"][1]["id"], hit=True)))
            hist = os.path.join(tmp, "hist.csv")
            import contextlib, io
            with contextlib.redirect_stdout(io.StringIO()):
                rc = S.main([rpt, "--layout", os.path.join(folder, "layout.json"), "--history", hist])
            self.assertEqual(rc, 0)
            ET.parse(os.path.join(folder, "debrief.svg"))
            with open(os.path.join(folder, "debrief.md")) as fh:
                md = fh.read()
            self.assertIn("funnel stop", md)
            with open(hist) as fh:
                rows = list(csv.DictReader(fh))
            self.assertEqual(len(rows), 1)
            self.assertEqual(rows[0]["seed"], str(self.L["seed"]))
        finally:
            shutil.rmtree(tmp)


class AdaptiveTest(unittest.TestCase):
    def row(self, d, grade, **sk):
        base = {s: 90 for s in S.SKILLS}
        base.update(sk)
        r = {"difficulty": str(d), "grade": grade}
        r.update({"sk_" + k: str(v) for k, v in base.items()})
        return r

    def test_no_history(self):
        self.assertEqual(S.recommend([])[0], 0)

    def test_up_after_three_Q(self):
        rows = [self.row(2, "Q")] * 3
        self.assertEqual(S.recommend(rows)[0], 3)

    def test_stays_after_mixed(self):
        rows = [self.row(2, "Q"), self.row(2, "Q-"), self.row(2, "Q")]
        self.assertEqual(S.recommend(rows)[0], 2)

    def test_down_after_two_U(self):
        rows = [self.row(3, "U"), self.row(3, "Q"), self.row(3, "U")]
        self.assertEqual(S.recommend(rows)[0], 2)

    def test_caps(self):
        self.assertEqual(S.recommend([self.row(5, "Q")] * 3)[0], 5)
        self.assertEqual(S.recommend([self.row(0, "U")] * 3)[0], 0)

    def test_focus_is_weakest_skill(self):
        rows = [self.row(2, "Q-", funnel=40, pid=95)] * 4
        self.assertEqual(S.recommend(rows)[1], "funnel")
        rows = [self.row(2, "Q")] * 4
        self.assertIsNone(S.recommend(rows)[1])

    def test_generator_auto_reads_history(self):
        tmp = tempfile.mkdtemp()
        try:
            hist = os.path.join(tmp, "h.csv")
            with open(hist, "w", newline="") as f:
                w = csv.DictWriter(f, fieldnames=S.HISTORY_FIELDS)
                w.writeheader()
                for _ in range(3):
                    row = {k: "" for k in S.HISTORY_FIELDS}
                    row.update(difficulty="1", grade="Q", **{"sk_" + s: 95 for s in S.SKILLS})
                    row["sk_awareness"] = 30
                    w.writerow(row)
            d, f_, _ = G.auto_settings(hist)
            self.assertEqual((d, f_), (2, "awareness"))
            self.assertEqual(G.main(["--difficulty", "auto", "--focus", "auto", "--seed", "3",
                                     "--history", hist, "--out", tmp]), 0)
            L = json.load(open(os.path.join(tmp, "kh_d2_3", "layout.json")))
            self.assertEqual(L["focus"], "awareness")
        finally:
            shutil.rmtree(tmp)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Randomized kill house generator for the Arma 3 solo-JTAC training kit.

Builds a new single-story shoot house every run: a corridor (straight, L, T or
cross), rooms cut from the space around it, closets, connecting doors, glass
panels and dead man's corners, then places hostiles and civilians.

Outputs one folder per house:
  layout.json      everything below, in metres, for the scorer
  kh_layout.sqf    the same data as an SQF hashmap for arma/killhouse/kh_build.sqf
  floorplan.svg    the plan (no enemy positions) for a pre-run look, if wanted
  answer_key.svg   the plan with every hostile and civilian (debrief only)

Python 3.8+, standard library only.

  python3 killhouse_gen.py --difficulty 2
  python3 killhouse_gen.py --difficulty auto --focus auto      # follows your history
  python3 killhouse_gen.py --difficulty 3 --seed 1234 --out ../missions/killhouse
"""
import argparse
import json
import os
import random
import sys
from collections import deque

CELL = 1.25  # metres per grid cell; a door is one cell wide

# Difficulty table. Sizes in cells. Ranges are inclusive (lo, hi).
DIFFICULTY = {
    0: dict(w=(12, 13), h=(8, 9), corridor="straight", max_room=30, max_side=8, hostiles=(2, 3), civs=(0, 0),
            glass=(0, 0), closets=(0, 0), dmc=(0, 0), roamers=(0, 0), loops=(0, 0), skill=0.20,
            via_room=0.0, mixed_rooms=False, stances=("UP",)),
    1: dict(w=(14, 15), h=(10, 11), corridor="straight", max_room=24, max_side=7, hostiles=(3, 4), civs=(1, 1),
            glass=(0, 1), closets=(0, 1), dmc=(0, 0), roamers=(0, 0), loops=(0, 0), skill=0.30,
            via_room=0.0, mixed_rooms=False, stances=("UP", "MIDDLE")),
    2: dict(w=(16, 17), h=(12, 13), corridor="L", max_room=20, max_side=7, hostiles=(4, 6), civs=(1, 2),
            glass=(1, 1), closets=(1, 1), dmc=(0, 1), roamers=(0, 0), loops=(0, 1), skill=0.40,
            via_room=0.15, mixed_rooms=False, stances=("UP", "MIDDLE")),
    3: dict(w=(18, 19), h=(14, 15), corridor="T", max_room=20, max_side=7, hostiles=(5, 8), civs=(2, 3),
            glass=(1, 2), closets=(1, 2), dmc=(1, 1), roamers=(1, 1), loops=(1, 1), skill=0.50,
            via_room=0.25, mixed_rooms=True, stances=("UP", "MIDDLE", "DOWN")),
    4: dict(w=(21, 22), h=(15, 16), corridor="T", max_room=24, max_side=7, hostiles=(7, 10), civs=(3, 3),
            glass=(2, 2), closets=(2, 2), dmc=(1, 2), roamers=(2, 2), loops=(1, 2), skill=0.60,
            via_room=0.30, mixed_rooms=True, stances=("UP", "MIDDLE", "DOWN")),
    5: dict(w=(23, 24), h=(17, 18), corridor="cross", max_room=24, max_side=7, hostiles=(8, 12), civs=(3, 4),
            glass=(2, 3), closets=(2, 3), dmc=(2, 2), roamers=(3, 3), loops=(2, 2), skill=0.70,
            via_room=0.35, mixed_rooms=True, stances=("UP", "MIDDLE", "DOWN")),
}

# What --focus biases toward, keyed by the weakest skill from killhouse_score.py.
FOCUS = {
    "speed":        dict(hostiles=-1, rooms_bonus=2),
    "funnel":       dict(loops=+1, via_room=+0.15, rooms_bonus=2),
    "pid":          dict(civs=+2, mixed_rooms=True),
    "survival":     dict(roamers=+1, hostiles=+1),
    "thoroughness": dict(closets=+1, via_room=+0.2),
    "awareness":    dict(glass=+1, dmc=+1),
}

OUTSIDE = -1
CORRIDOR = 0


# ----------------------------------------------------------------------------- grid building

def make_corridor(w, h, kind, rng):
    """Return the set of corridor cells (2 cells wide) and the entry edge."""
    cells = set()
    cy = rng.randint(h // 2 - 2, h // 2)  # bottom row of the 2-wide horizontal corridor
    if kind == "straight":
        for x in range(w):
            cells |= {(x, cy), (x, cy + 1)}
    elif kind == "L":
        xm = rng.randint(w // 2, w - 5)
        for x in range(0, xm + 2):
            cells |= {(x, cy), (x, cy + 1)}
        up = rng.random() < 0.5
        ys = range(cy, h) if up else range(0, cy + 2)
        for y in ys:
            cells |= {(xm, y), (xm + 1, y)}
    elif kind in ("T", "cross"):
        for x in range(w):
            cells |= {(x, cy), (x, cy + 1)}
        xm = rng.randint(w // 2 - 2, w // 2 + 1)
        up = rng.random() < 0.5
        branches = [up] if kind == "T" else [True, False]
        for b in branches:
            ys = range(cy, h) if b else range(0, cy + 2)
            for y in ys:
                cells |= {(xm, y), (xm + 1, y)}
    else:
        raise ValueError(kind)
    # Entry: west end of the horizontal corridor, lower of the two cells.
    entry = dict(cell=(0, cy), side="W")
    return cells, entry


def free_rects(w, h, taken):
    """Greedy rectangle decomposition of the non-corridor cells."""
    assigned = set(taken)
    rects = []
    for y in range(h):
        for x in range(w):
            if (x, y) in assigned:
                continue
            x1 = x
            while x1 + 1 < w and (x1 + 1, y) not in assigned:
                x1 += 1
            y1 = y
            while y1 + 1 < h and all((xx, y1 + 1) not in assigned for xx in range(x, x1 + 1)):
                y1 += 1
            rects.append((x, y, x1 - x + 1, y1 - y + 1))
            for yy in range(y, y1 + 1):
                for xx in range(x, x1 + 1):
                    assigned.add((xx, yy))
    return rects


def bsp(rect, max_area, rng, min_side=3, max_side=6):
    x, y, rw, rh = rect
    if rw * rh <= max_area and max(rw, rh) <= max_side:
        return [rect]
    horizontal_cut = rh > rw or (rh == rw and rng.random() < 0.5)
    side = rh if horizontal_cut else rw
    if side < 2 * min_side:
        # Can't split along the long side; try the other one, else keep.
        horizontal_cut = not horizontal_cut
        side = rh if horizontal_cut else rw
        if side < 2 * min_side:
            return [rect]
    cut = rng.randint(min_side, side - min_side)
    if horizontal_cut:
        a, b = (x, y, rw, cut), (x, y + cut, rw, rh - cut)
    else:
        a, b = (x, y, cut, rh), (x + cut, y, rw - cut, rh)
    return bsp(a, max_area, rng, min_side, max_side) + bsp(b, max_area, rng, min_side, max_side)


def neighbours4(c):
    x, y = c
    return [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]


class House:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.label = {}          # cell -> region id
        self.regions = {}        # id -> dict(kind, cells)
        self.doors = []          # dict(id, a, b, edge=((x,y),(x2,y2)))
        self.glass = []          # dict(id, edges=[...], between=(a,b), facing_door)
        self.dmc = []            # dict(id, region, cells, door)
        self.entry = None

    def at(self, c):
        x, y = c
        if x < 0 or y < 0 or x >= self.w or y >= self.h:
            return OUTSIDE
        return self.label[c]

    def shared_edges(self, a, b):
        """Cell edges between region a and region b, as (cell_in_a, cell_in_b)."""
        out = []
        for c in self.regions[a]["cells"]:
            for n in neighbours4(c):
                if self.at(n) == b:
                    out.append((c, n))
        return out

    def adjacency(self):
        adj = {r: set() for r in self.regions}
        for c, r in self.label.items():
            for n in neighbours4(c):
                o = self.at(n)
                if o not in (OUTSIDE, r):
                    adj[r].add(o)
        return adj

    def door_graph(self):
        g = {r: set() for r in self.regions}
        for d in self.doors:
            g[d["a"]].add(d["b"])
            g[d["b"]].add(d["a"])
        return g

    def reachable(self, start=CORRIDOR):
        g = self.door_graph()
        seen = {start}
        q = deque([start])
        while q:
            r = q.popleft()
            for n in g[r]:
                if n not in seen:
                    seen.add(n)
                    q.append(n)
        return seen


def edge_key(c, n):
    return tuple(sorted([c, n]))


def pick_door_edge(house, a, b, rng, used_edges):
    edges = house.shared_edges(a, b)
    if not edges:
        return None

    def is_corner(cell, region):
        same = [n for n in neighbours4(cell) if house.at(n) == region]
        return len(same) <= 2

    def touches_used(c, n):
        for (uc, un) in used_edges:
            if min(abs(uc[0] - c[0]) + abs(uc[1] - c[1]), abs(un[0] - n[0]) + abs(un[1] - n[1])) <= 1:
                return True
        return False

    good = [e for e in edges if not is_corner(e[0], a) and not is_corner(e[1], b) and not touches_used(*e)]
    pool = good or [e for e in edges if not touches_used(*e)] or edges
    return rng.choice(pool)


def add_door(house, a, b, rng, used):
    e = pick_door_edge(house, a, b, rng, used)
    if e is None:
        return None
    used.append(e)
    d = dict(id=len(house.doors), a=a, b=b, edge=e)
    house.doors.append(d)
    return d


def build_house(diff, rng, focus=None):
    p = dict(DIFFICULTY[diff])
    if focus and focus in FOCUS:
        for k, v in FOCUS[focus].items():
            if k == "rooms_bonus":
                p["w"] = (p["w"][0] + v, p["w"][1] + v)
            elif isinstance(v, bool):
                p[k] = v
            elif isinstance(v, float):
                p[k] = min(0.6, p[k] + v)
            else:
                lo, hi = p[k]
                p[k] = (max(0, lo + v), max(0, hi + v))
    w = rng.randint(*p["w"])
    h = rng.randint(*p["h"])
    house = House(w, h)
    corr, entry = make_corridor(w, h, p["corridor"], rng)
    house.entry = entry
    house.regions[CORRIDOR] = dict(kind="corridor", cells=sorted(corr))
    for c in corr:
        house.label[c] = CORRIDOR

    rid = 1
    for rect in free_rects(w, h, corr):
        for (x, y, rw, rh) in bsp(rect, p["max_room"], rng, 3, p["max_side"]):
            cells = [(xx, yy) for yy in range(y, y + rh) for xx in range(x, x + rw)]
            house.regions[rid] = dict(kind="room", cells=cells)
            for c in cells:
                house.label[c] = rid
            rid += 1

    # Merge slivers (any side of 1 cell, or area < 4) into the neighbouring room with the longest shared wall.
    changed = True
    while changed:
        changed = False
        for r in list(house.regions):
            if r == CORRIDOR:
                continue
            cells = house.regions[r]["cells"]
            xs = {c[0] for c in cells}
            ys = {c[1] for c in cells}
            if len(cells) >= 4 and len(xs) >= 2 and len(ys) >= 2:
                continue
            counts = {}
            for c in cells:
                for n in neighbours4(c):
                    o = house.at(n)
                    if o not in (OUTSIDE, CORRIDOR, r):
                        counts[o] = counts.get(o, 0) + 1
            if not counts:
                # Only touches corridor: fold it into the corridor (a wider spot).
                target = CORRIDOR
            else:
                target = max(counts, key=counts.get)
            house.regions[target]["cells"] = sorted(house.regions[target]["cells"] + cells)
            for c in cells:
                house.label[c] = target
            del house.regions[r]
            changed = True
            break

    # Closets: carve a 2x2 out of a corner of big rooms.
    n_closets = rng.randint(*p["closets"])
    big = [r for r in house.regions if r != CORRIDOR and len(house.regions[r]["cells"]) >= 12
           and len({c[0] for c in house.regions[r]["cells"]}) >= 4 and len({c[1] for c in house.regions[r]["cells"]}) >= 3]
    rng.shuffle(big)
    for r in big[:n_closets]:
        cells = set(house.regions[r]["cells"])
        xs = sorted({c[0] for c in cells})
        ys = sorted({c[1] for c in cells})
        corners = [(xs[0], ys[0], 1, 1), (xs[-1], ys[0], -1, 1), (xs[0], ys[-1], 1, -1), (xs[-1], ys[-1], -1, -1)]
        rng.shuffle(corners)
        for (cx, cy, dx, dy) in corners:
            block = {(cx, cy), (cx + dx, cy), (cx, cy + dy), (cx + dx, cy + dy)}
            if block <= cells:
                # Don't cut the room's only contact with the corridor.
                rest = cells - block
                touches = any(house.at(n) == CORRIDOR for c in rest for n in neighbours4(c))
                touched = any(house.at(n) == CORRIDOR for c in cells for n in neighbours4(c))
                if touched and not touches:
                    continue
                house.regions[r]["cells"] = sorted(rest)
                house.regions[rid] = dict(kind="closet", cells=sorted(block), parent=r)
                for c in block:
                    house.label[c] = rid
                rid += 1
                break

    # Renumber regions 1..n for tidy output.
    order = [CORRIDOR] + sorted(r for r in house.regions if r != CORRIDOR)
    remap = {old: new for new, old in enumerate(order)}
    house.regions = {remap[r]: v for r, v in house.regions.items()}
    for v in house.regions.values():
        if "parent" in v:
            v["parent"] = remap[v["parent"]]
    house.label = {c: remap[r] for c, r in house.label.items()}

    # Doors.
    used = []
    adj = house.adjacency()
    rooms = [r for r in house.regions if r != CORRIDOR]
    for r in rooms:
        reg = house.regions[r]
        if reg["kind"] == "closet":
            add_door(house, r, reg["parent"], rng, used)
        elif CORRIDOR in adj[r] and rng.random() >= p["via_room"]:
            add_door(house, CORRIDOR, r, rng, used)
    # Connect whatever isn't reachable through a reachable neighbour (rooms off rooms).
    for _ in range(200):
        reach = house.reachable()
        missing = [r for r in house.regions if r not in reach]
        if not missing:
            break
        progress = False
        for r in missing:
            opts = [n for n in adj[r] if n in reach and house.regions[n]["kind"] != "closet"]
            if opts:
                rooms_first = [n for n in opts if n != CORRIDOR] or opts
                add_door(house, rng.choice(rooms_first), r, rng, used)
                progress = True
                break
        if not progress:
            # Isolated pocket with only closet neighbours: open to anything adjacent.
            r = missing[0]
            add_door(house, rng.choice(sorted(adj[r])), r, rng, used)
    # Extra loop doors between already-connected rooms.
    loops = rng.randint(*p["loops"])
    pairs = []
    g = house.door_graph()
    for a in rooms:
        for b in adj[a]:
            if b > a and b not in g[a] and house.regions[a]["kind"] == "room" and house.regions[b]["kind"] == "room":
                pairs.append((a, b))
    rng.shuffle(pairs)
    for (a, b) in pairs[:loops]:
        add_door(house, a, b, rng, used)

    door_edges = {edge_key(*d["edge"]) for d in house.doors}

    # Glass: on the wall facing a door, between two regions.
    n_glass = rng.randint(*p["glass"])
    cands = []
    for d in house.doors:
        for room, other in ((d["b"], d["a"]), (d["a"], d["b"])):
            if house.regions[room]["kind"] != "room":
                continue
            inside = d["edge"][1] if d["b"] == room else d["edge"][0]
            outside = d["edge"][0] if d["b"] == room else d["edge"][1]
            dx, dy = inside[0] - outside[0], inside[1] - outside[1]   # direction into the room
            # Walk to the far wall.
            c = inside
            while house.at((c[0] + dx, c[1] + dy)) == room:
                c = (c[0] + dx, c[1] + dy)
            beyond = (c[0] + dx, c[1] + dy)
            far = house.at(beyond)
            if far in (OUTSIDE, room):
                continue
            # Two cells wide if possible, perpendicular to the view direction.
            px, py = abs(dy), abs(dx)
            edges = [(c, beyond)]
            c2, b2 = (c[0] + px, c[1] + py), (beyond[0] + px, beyond[1] + py)
            if house.at(c2) == room and house.at(b2) == far:
                edges.append((c2, b2))
            if any(edge_key(*e) in door_edges for e in edges):
                continue
            cands.append(dict(edges=edges, between=(room, far), facing_door=d["id"]))
    rng.shuffle(cands)
    taken = set()
    for gl in cands:
        if len(house.glass) >= n_glass:
            break
        keys = {edge_key(*e) for e in gl["edges"]}
        if keys & taken:
            continue
        taken |= keys
        gl["id"] = len(house.glass)
        house.glass.append(gl)

    # Dead man's corners: far corners of dead-end rooms (one door).
    n_dmc = rng.randint(*p["dmc"])
    g = house.door_graph()
    dead_ends = [r for r in rooms if house.regions[r]["kind"] == "room" and len(g[r]) == 1
                 and len(house.regions[r]["cells"]) >= 9]
    rng.shuffle(dead_ends)
    for r in dead_ends[:n_dmc]:
        d = next(d for d in house.doors if r in (d["a"], d["b"]))
        inside = d["edge"][1] if d["b"] == r else d["edge"][0]
        cells = house.regions[r]["cells"]
        corners = [c for c in cells if sum(1 for n in neighbours4(c) if house.at(n) == r) == 2]
        corners.sort(key=lambda c: -(abs(c[0] - inside[0]) + abs(c[1] - inside[1])))
        house.dmc.append(dict(id=len(house.dmc), region=r, cells=corners[:2], door=d["id"],
                              exit_to=d["a"] if d["b"] == r else d["b"]))

    return house, p


# ----------------------------------------------------------------------------- people

def door_inside_cell(house, d, region):
    return d["edge"][1] if house.at(d["edge"][1]) == region else d["edge"][0]


def place_people(house, p, rng):
    rooms = [r for r in house.regions if r != CORRIDOR]
    n_host = rng.randint(*p["hostiles"])
    n_civ = rng.randint(*p["civs"])
    n_roam = min(rng.randint(*p["roamers"]), n_host)
    occupied = set()
    dmc_cells = {c for dm in house.dmc for c in dm["cells"]}
    people = []

    def room_doors(r):
        return [d for d in house.doors if r in (d["a"], d["b"])]

    def spot(r, prefer_hidden=True):
        cells = [c for c in house.regions[r]["cells"] if c not in occupied and c not in dmc_cells
                 and all(n not in occupied for n in neighbours4(c))]
        if not cells:
            return None
        if prefer_hidden and house.regions[r]["kind"] != "corridor":
            doors = [door_inside_cell(house, d, r) for d in room_doors(r)]

            def hidden_score(c):
                # Hard corners: next to a wall that holds a door, off the door's line.
                s = 0
                for dc in doors:
                    off_line = c[0] != dc[0] and c[1] != dc[1]
                    dist = abs(c[0] - dc[0]) + abs(c[1] - dc[1])
                    s += (2 if off_line else 0) + min(dist, 3)
                walls = sum(1 for n in neighbours4(c) if house.at(n) != r)
                return s + walls + rng.random()
            cells.sort(key=hidden_score, reverse=True)
            return cells[0] if rng.random() < 0.7 else rng.choice(cells[: max(1, len(cells) // 2)])
        return rng.choice(cells)

    def face_toward_door(c, r):
        doors = [door_inside_cell(house, d, r) for d in room_doors(r)]
        if not doors:
            return rng.randint(0, 359)
        dc = min(doors, key=lambda d: abs(d[0] - c[0]) + abs(d[1] - c[1]))
        import math
        ang = math.degrees(math.atan2(dc[0] - c[0], dc[1] - c[1])) % 360   # Arma: 0 = north (+y)
        return round(ang)

    host_rooms = []
    weights = {r: (3 if house.regions[r]["kind"] == "room" else 1) for r in rooms}
    # One hostile beside each DMC room's exit, so the corner is a real trap.
    for dm in house.dmc:
        host_rooms.append(dm["exit_to"])
    while len(host_rooms) < n_host:
        pool = [r for r in rooms if host_rooms.count(r) < (2 if house.regions[r]["kind"] == "room" else 1)]
        if not pool:
            break
        host_rooms.append(rng.choices(pool, weights=[weights[r] for r in pool])[0])
    host_rooms = host_rooms[:max(n_host, len(house.dmc))]

    for i, r in enumerate(host_rooms):
        c = spot(r)
        if c is None:
            continue
        occupied.add(c)
        people.append(dict(id=len(people), side="EAST", region=r, cell=c,
                           dir=face_toward_door(c, r), stance=rng.choice(p["stances"]),
                           behaviour="static"))
    hostiles = [q for q in people if q["side"] == "EAST"]
    for q in rng.sample(hostiles, min(n_roam, len(hostiles))):
        q["behaviour"] = "roam"

    hostile_rooms = {q["region"] for q in hostiles}
    civ_pool = [r for r in rooms if p["mixed_rooms"] or r not in hostile_rooms]
    if not civ_pool:
        civ_pool = rooms
    for _ in range(n_civ):
        r = rng.choice(civ_pool)
        c = spot(r, prefer_hidden=False)
        if c is None:
            continue
        occupied.add(c)
        people.append(dict(id=len(people), side="CIV", region=r, cell=c,
                           dir=face_toward_door(c, r), stance=rng.choice(("UP", "MIDDLE")),
                           behaviour="cower"))
    return people


# ----------------------------------------------------------------------------- walls & export

def wall_runs(house):
    """Merge every wall cell-edge into straight runs. Returns list of dict(type, a, b) in cell-corner coords."""
    door_edges = {edge_key(*d["edge"]) for d in house.doors}
    entry = house.entry["cell"]
    glass_edges = {edge_key(*e) for g in house.glass for e in g["edges"]}
    segs = {"wall": [], "glass": []}
    # Vertical edges: between (x-1,y) and (x,y), drawn at x from y to y+1.
    for x in range(house.w + 1):
        for y in range(house.h):
            a, b = house.at((x - 1, y)), house.at((x, y))
            if a == b:
                continue
            k = edge_key((x - 1, y), (x, y))
            if k in door_edges or (x == 0 and (x, y) == entry):
                continue
            t = "glass" if k in glass_edges else "wall"
            segs[t].append(("v", x, y))
    for y in range(house.h + 1):
        for x in range(house.w):
            a, b = house.at((x, y - 1)), house.at((x, y))
            if a == b:
                continue
            k = edge_key((x, y - 1), (x, y))
            if k in door_edges:
                continue
            t = "glass" if k in glass_edges else "wall"
            segs[t].append(("h", x, y))
    runs = []
    for t, lst in segs.items():
        s = set(lst)
        for (o, i, j) in sorted(lst):
            prev = (o, i, j - 1) if o == "v" else (o, i - 1, j)
            if prev in s:
                continue
            k = 0
            while ((o, i, j + k + 1) if o == "v" else (o, i + k + 1, j)) in s:
                k += 1
            if o == "v":
                runs.append(dict(type=t, a=(i, j), b=(i, j + k + 1)))
            else:
                runs.append(dict(type=t, a=(i, j), b=(i + k + 1, j)))
    return runs


def m(v):
    return round(v * CELL, 3)


def cell_centre(c):
    return [m(c[0] + 0.5), m(c[1] + 0.5)]


def edge_midpoint(e):
    (x1, y1), (x2, y2) = e
    return [m((x1 + x2) / 2 + 0.5), m((y1 + y2) / 2 + 0.5)]


def edge_axis(e):
    (x1, y1), (x2, y2) = e
    return "x" if x1 != x2 else "y"   # the axis you walk along to go through it


def to_layout(house, p, people, seed, diff, focus):
    runs = wall_runs(house)
    regions = []
    for r, v in sorted(house.regions.items()):
        xs = [c[0] for c in v["cells"]]
        ys = [c[1] for c in v["cells"]]
        regions.append(dict(id=r, kind=v["kind"], cells=[list(c) for c in v["cells"]],
                            bbox=[m(min(xs)), m(min(ys)), m(max(xs) + 1), m(max(ys) + 1)],
                            area_m2=round(len(v["cells"]) * CELL * CELL, 2)))
    doors = [dict(id=d["id"], a=d["a"], b=d["b"], edge=[list(d["edge"][0]), list(d["edge"][1])],
                  pos=edge_midpoint(d["edge"]), axis=edge_axis(d["edge"])) for d in house.doors]
    ex, ey = house.entry["cell"]
    entry = dict(cell=[ex, ey], pos=[0.0, m(ey + 0.5)], outside=[m(-1.0), m(ey + 0.5)], axis="x")
    glass = [dict(id=g["id"], between=list(g["between"]), facing_door=g["facing_door"],
                  edges=[[list(a), list(b)] for a, b in g["edges"]],
                  pos=edge_midpoint(g["edges"][0])) for g in house.glass]
    dmc = [dict(id=d["id"], region=d["region"], door=d["door"], exit_to=d["exit_to"],
                cells=[list(c) for c in d["cells"]], pos=[cell_centre(c) for c in d["cells"]]) for d in house.dmc]
    ppl = [dict(q, cell=list(q["cell"]), pos=cell_centre(q["cell"])) for q in people]
    rooms = [r for r in regions if r["kind"] != "corridor"]
    par = round(10 + 7 * len(rooms) + 3 * sum(1 for q in people if q["side"] == "EAST"))
    return dict(version=1, seed=seed, difficulty=diff, focus=focus or "", cell=CELL,
                size_cells=[house.w, house.h], size_m=[m(house.w), m(house.h)],
                corridor=p["corridor"], ai_skill=p["skill"], par_s=par,
                entry=entry, regions=regions, doors=doors, glass=glass, dmc=dmc,
                walls=[dict(type=r["type"], a=[m(r["a"][0]), m(r["a"][1])], b=[m(r["b"][0]), m(r["b"][1])])
                       for r in runs],
                people=ppl)


def validate(layout):
    """Raise AssertionError if the house breaks any rule. Used by the tests and on every build."""
    regions = {r["id"]: r for r in layout["regions"]}
    seen = set()
    for r in layout["regions"]:
        for c in r["cells"]:
            t = tuple(c)
            assert t not in seen, "overlapping regions at %s" % (t,)
            seen.add(t)
    w, h = layout["size_cells"]
    assert len(seen) == w * h, "grid not fully covered"
    g = {r: set() for r in regions}
    for d in layout["doors"]:
        g[d["a"]].add(d["b"])
        g[d["b"]].add(d["a"])
        (x1, y1), (x2, y2) = d["edge"]
        assert abs(x1 - x2) + abs(y1 - y2) == 1, "door edge not between neighbours"
        cell_reg = {tuple(c): r["id"] for r in layout["regions"] for c in r["cells"]}
        assert {cell_reg[(x1, y1)], cell_reg[(x2, y2)]} == {d["a"], d["b"]}, "door on wrong wall"
    reach, q = {0}, deque([0])
    while q:
        r = q.popleft()
        for n in g[r]:
            if n not in reach:
                reach.add(n)
                q.append(n)
    assert reach == set(regions), "unreachable regions: %s" % sorted(set(regions) - reach)
    cells = set()
    for pp in layout["people"]:
        t = tuple(pp["cell"])
        assert t not in cells, "two people in one cell"
        cells.add(t)
        assert t in {tuple(c) for c in regions[pp["region"]]["cells"]}, "person outside own region"
    for r in layout["regions"]:
        if r["kind"] == "closet":
            assert len(g[r["id"]]) == 1, "closet with more than one door"
    return True


# ----------------------------------------------------------------------------- SQF / SVG

def sqf(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(round(v, 3)) if isinstance(v, float) else str(v)
    if isinstance(v, str):
        return '"' + v.replace('"', '""') + '"'
    if isinstance(v, (list, tuple)):
        return "[" + ",".join(sqf(x) for x in v) + "]"
    if isinstance(v, dict):
        return "createHashMapFromArray [" + ",".join("[%s,%s]" % (sqf(k), sqf(x)) for k, x in v.items()) + "]"
    raise TypeError(type(v))


def to_sqf(layout):
    keep = {k: layout[k] for k in ("seed", "difficulty", "cell", "size_m", "ai_skill", "par_s",
                                    "entry", "doors", "glass", "dmc", "walls", "people")}
    keep["regions"] = [dict(id=r["id"], kind=r["kind"], cells=r["cells"], bbox=r["bbox"]) for r in layout["regions"]]
    return ("// Generated by tools/killhouse_gen.py - do not edit by hand.\n"
            "// seed %d, difficulty %d\n" % (layout["seed"], layout["difficulty"])
            + "KH_LAYOUT = " + sqf(keep) + ";\n")


SVG_SCALE = 24  # px per metre


def svg_plan(layout, show_people=False, overlay=None):
    """overlay: optional dict(path=[[t,x,y],...], marks=[dict(x,y,kind,label)]) from the scorer."""
    s = SVG_SCALE
    W, H = layout["size_m"]
    pad = 50
    pw, ph = W * s + 2 * pad, H * s + 2 * pad + 60

    def X(x):
        return pad + x * s

    def Y(y):
        return pad + (H - y) * s   # north up

    out = ['<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" '
           'font-family="Helvetica, Arial, sans-serif">' % (pw, ph, pw, ph),
           '<rect width="100%" height="100%" fill="#f7f5ef"/>']
    for r in layout["regions"]:
        fill = {"corridor": "#e6e1d3", "closet": "#d9d2bf"}.get(r["kind"], "#fbfaf6")
        for (cx, cy) in r["cells"]:
            out.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s"/>' % (
                X(cx * layout["cell"]), Y((cy + 1) * layout["cell"]), layout["cell"] * s, layout["cell"] * s, fill))
    for d in layout["dmc"]:
        for (px, py) in d["pos"]:
            half = layout["cell"] * s / 2
            out.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="#c0392b" fill-opacity="0.18" '
                       'stroke="#c0392b" stroke-dasharray="3 2"/>' % (X(px) - half, Y(py) - half, 2 * half, 2 * half))
    for r in layout["regions"]:
        if r["kind"] == "corridor":
            continue
        bx0, by0, bx1, by1 = r["bbox"]
        cxm, cym = (bx0 + bx1) / 2, (by0 + by1) / 2
        cc = layout["cell"]
        lx, ly = min((((c[0] + 0.5) * cc - cxm) ** 2 + ((c[1] + 0.5) * cc - cym) ** 2,
                                                  (c[0] + 0.5) * cc, (c[1] + 0.5) * cc) for c in r["cells"])[1:]
        out.append('<text x="%.1f" y="%.1f" font-size="11" fill="#8a8370" text-anchor="middle">R%d</text>' % (
            X(lx), Y(ly) + 4, r["id"]))
    for wl in layout["walls"]:
        (x1, y1), (x2, y2) = wl["a"], wl["b"]
        if wl["type"] == "glass":
            out.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="#2e86c1" stroke-width="5"/>' % (
                X(x1), Y(y1), X(x2), Y(y2)))
        else:
            out.append('<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f" stroke="#2b2b2b" stroke-width="4" '
                       'stroke-linecap="square"/>' % (X(x1), Y(y1), X(x2), Y(y2)))
    ex, ey = layout["entry"]["pos"]
    out.append('<polygon points="%.1f,%.1f %.1f,%.1f %.1f,%.1f" fill="#27ae60"/>' % (
        X(ex) - 18, Y(ey) - 8, X(ex) - 18, Y(ey) + 8, X(ex) - 4, Y(ey)))
    out.append('<text x="%.1f" y="%.1f" font-size="11" fill="#27ae60" text-anchor="middle">ENTRY</text>' % (
        X(ex) - 11, Y(ey) + 22))
    if show_people:
        for q in layout["people"]:
            px, py = q["pos"]
            col = "#c0392b" if q["side"] == "EAST" else "#27ae60"
            killed = overlay and q["id"] in overlay.get("dead", set())
            if killed:
                out.append('<g stroke="%s" stroke-width="3"><line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f"/>'
                           '<line x1="%.1f" y1="%.1f" x2="%.1f" y2="%.1f"/></g>' % (
                               col, X(px) - 6, Y(py) - 6, X(px) + 6, Y(py) + 6, X(px) - 6, Y(py) + 6, X(px) + 6, Y(py) - 6))
            else:
                out.append('<circle cx="%.1f" cy="%.1f" r="6" fill="%s"/>' % (X(px), Y(py), col))
            if q["side"] == "EAST" and q.get("behaviour") == "roam":
                out.append('<circle cx="%.1f" cy="%.1f" r="10" fill="none" stroke="%s" stroke-dasharray="2 2"/>' % (
                    X(px), Y(py), col))
    if overlay:
        pts = overlay.get("path", [])
        if len(pts) > 1:
            out.append('<polyline fill="none" stroke="#6c3483" stroke-width="2" stroke-opacity="0.8" points="%s"/>' % (
                " ".join("%.1f,%.1f" % (X(x), Y(y)) for _, x, y in pts)))
        colours = {"funnel": "#e67e22", "hit": "#c0392b", "civ": "#d4ac0d", "glass": "#2e86c1", "dmc": "#922b21"}
        for mk in overlay.get("marks", []):
            col = colours.get(mk["kind"], "#000")
            out.append('<circle cx="%.1f" cy="%.1f" r="9" fill="none" stroke="%s" stroke-width="3"/>' % (
                X(mk["x"]), Y(mk["y"]), col))
            if mk.get("label"):
                out.append('<text x="%.1f" y="%.1f" font-size="10" fill="%s">%s</text>' % (
                    X(mk["x"]) + 11, Y(mk["y"]) - 8, col, mk["label"]))
    leg_y = H * s + 2 * pad + 20
    title = "Kill house  seed %d  difficulty %d  %s corridor  par %ds" % (
        layout["seed"], layout["difficulty"], layout["corridor"], layout["par_s"])
    out.append('<text x="%d" y="%d" font-size="13" font-weight="bold" fill="#2b2b2b">%s</text>' % (pad, leg_y, title))
    legend = "black wall  |  blue glass  |  red dashed = dead man's corner  |  1 grid cell = %.2f m" % layout["cell"]
    if show_people:
        legend += "  |  red hostile  green civilian  dashed ring roams"
    out.append('<text x="%d" y="%d" font-size="11" fill="#555">%s</text>' % (pad, leg_y + 18, legend))
    out.append("</svg>")
    return "\n".join(out)


# ----------------------------------------------------------------------------- adaptive difficulty

def auto_settings(history_path):
    """Read scores/killhouse_history.csv and pick (difficulty, focus) for the next run."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from killhouse_score import load_history, recommend
    return recommend(load_history(history_path))


def generate(diff, seed, focus=None):
    rng = random.Random(seed)
    for attempt in range(50):
        house, p = build_house(diff, rng, focus)
        people = place_people(house, p, rng)
        layout = to_layout(house, p, people, seed, diff, focus)
        try:
            validate(layout)
        except AssertionError:
            continue
        hostiles = [q for q in layout["people"] if q["side"] == "EAST"]
        if len(hostiles) < DIFFICULTY[diff]["hostiles"][0]:
            continue
        layout["attempts"] = attempt + 1
        return layout
    raise RuntimeError("could not build a valid house for seed %d" % seed)


def write_outputs(layout, out_root):
    folder = os.path.join(out_root, "kh_d%d_%d" % (layout["difficulty"], layout["seed"]))
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "layout.json"), "w") as f:
        json.dump(layout, f, indent=1)
    with open(os.path.join(folder, "kh_layout.sqf"), "w") as f:
        f.write(to_sqf(layout))
    with open(os.path.join(folder, "floorplan.svg"), "w") as f:
        f.write(svg_plan(layout, show_people=False))
    with open(os.path.join(folder, "answer_key.svg"), "w") as f:
        f.write(svg_plan(layout, show_people=True))
    return folder


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--difficulty", default="0", help="0-5, or 'auto' to follow your history")
    ap.add_argument("--focus", default="", help="speed|funnel|pid|survival|thoroughness|awareness|auto")
    ap.add_argument("--seed", type=int, default=None)
    here = os.path.dirname(os.path.abspath(__file__))
    ap.add_argument("--out", default=os.path.join(here, "..", "missions", "killhouse"))
    ap.add_argument("--history", default=os.path.join(here, "..", "scores", "killhouse_history.csv"))
    a = ap.parse_args(argv)

    focus = a.focus or None
    if a.difficulty == "auto" or focus == "auto":
        d_auto, f_auto, why = auto_settings(a.history)
        diff = d_auto if a.difficulty == "auto" else int(a.difficulty)
        if focus == "auto":
            focus = f_auto
        print("auto: difficulty %d, focus %s  (%s)" % (diff, focus or "none", why))
    else:
        diff = int(a.difficulty)
    if diff not in DIFFICULTY:
        ap.error("difficulty must be 0-5")
    if focus and focus not in FOCUS:
        ap.error("unknown focus %r" % focus)
    seed = a.seed if a.seed is not None else random.SystemRandom().randint(1, 999999)
    layout = generate(diff, seed, focus)
    folder = write_outputs(layout, a.out)
    rooms = sum(1 for r in layout["regions"] if r["kind"] == "room")
    closets = sum(1 for r in layout["regions"] if r["kind"] == "closet")
    hostiles = sum(1 for q in layout["people"] if q["side"] == "EAST")
    civs = sum(1 for q in layout["people"] if q["side"] == "CIV")
    print("kill house seed %d  difficulty %d  %.0f x %.0f m  %s corridor" % (
        seed, diff, layout["size_m"][0], layout["size_m"][1], layout["corridor"]))
    print("  %d rooms, %d closets, %d doors, %d glass, %d dead man's corners" % (
        rooms, closets, len(layout["doors"]), len(layout["glass"]), len(layout["dmc"])))
    print("  %d hostiles, %d civilians, par %ds" % (hostiles, civs, layout["par_s"]))
    print("  -> %s" % folder)
    print("  Copy kh_layout.sqf into the mission's killhouse\\ folder (or run KH_fnc_load) and start kh_build.sqf.")
    return 0


if __name__ == "__main__":
    sys.exit(main())

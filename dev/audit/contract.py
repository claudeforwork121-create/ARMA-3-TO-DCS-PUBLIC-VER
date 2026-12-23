#!/usr/bin/env python3
"""The bridge's message contract, checked at all four seams from the code itself.

    python3 dev/audit/contract.py [repo]        prints nothing and exits 0 when every seam agrees

  Arma -> DLL -> DCS   every key an Arma call site sends (bridge_fnc_send) against what the DCS
                       handler for that type reads (m.<key>), after the DLL's renames
                       (x,y -> lat,lon; lx,ly -> llat,llon)
  DCS -> DLL           every field the mission script / export script sends for a type against the
                       DLL's struct for it: a required field that is never sent means every one is refused
  DLL -> Arma          the DLL's SQF array for each type against what the Arma handler reads
                       (_d select N, _d params [...]); checked with real arrays by test_stack.py

A key one side sends and the other never reads is a warning (a typo shows up here); a key one
side needs and the other never sends is an error.
"""
import os
import re
import sys

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", ".."))
errors, warnings = [], []

# looked at and fine: (type, key) -> why
KNOWN = {
    ("hit", "dmg"): "DCS's fallback for older Arma scripts that send no hit offset",
    ("hit", "rng"): "splash radius: DCS sizes an explosion by its power alone",
    ("hit", "weapon"): "public repo: the weapon name is only for the Arma log",
    ("mwarn", "ammo"): "a missile warner sees the launch, not the missile type: not shown",
    ("static", "hgt"): "DCS places a static at its own height",
}


def read(p):
    with open(os.path.join(ROOT, p), encoding="utf-8") as f:
        return f.read()


def no_sqf_comments(s):
    """SQF without // and /* */ comments, strings kept (an apostrophe in a comment isn't a quote)."""
    out, i, n = [], 0, len(s)
    while i < n:
        if s.startswith("//", i):
            j = s.find("\n", i); i = n if j < 0 else j; continue
        if s.startswith("/*", i):
            j = s.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        c = s[i]
        if c in "\"'":
            j = i + 1
            while j < n and not (s[j] == c and not (j + 1 < n and s[j + 1] == c)):
                j += 2 if (s[j] == c) else 1
            out.append(s[i:j + 1]); i = j + 1; continue
        out.append(c); i += 1
    return "".join(out)


def balanced(s, i, open_="[", close="]"):
    """s[i] is open_: the text up to its matching close (quotes respected)."""
    depth, q, j = 0, None, i
    while j < len(s):
        c = s[j]
        if q:
            if c == q:
                q = None
        elif c in "\"'":
            q = c
        elif c == open_:
            depth += 1
        elif c == close:
            depth -= 1
            if depth == 0:
                return s[i:j + 1]
        j += 1
    raise ValueError("unbalanced")


def top_level_items(arr):
    """'[a, [b, c], "d"]' -> ['a', '[b, c]', '"d"']"""
    inner, out, cur, depth, q = arr[1:-1], [], "", 0, None
    for c in inner:
        if q:
            cur += c
            if c == q:
                q = None
            continue
        if c in "\"'":
            q = c
        elif c in "[{(":
            depth += 1
        elif c in "]})":
            depth -= 1
        if c == "," and depth == 0:
            out.append(cur.strip()); cur = ""
            continue
        cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


# ------------------------------------------------------------------ Arma -> DLL -> DCS
def arma_sends():
    sends = {}   # t -> {key: [sites]}
    for d, _, fs in os.walk(os.path.join(ROOT, "arma")):
        for fn in fs:
            if not fn.endswith(".sqf"):
                continue
            p = os.path.relpath(os.path.join(d, fn), ROOT)
            s = no_sqf_comments(read(p))
            for m in re.finditer(r"createHashMapFromArray\s*\[", s):
                arr = balanced(s, m.end() - 1)
                tail = s[m.end() - 1 + len(arr):m.end() + len(arr) + 40]
                if "bridge_fnc_send" not in tail:
                    continue
                keys = {}
                for it in top_level_items(arr):
                    km = re.match(r'\[\s*"(\w+)"\s*,\s*(.*)\]$', it, re.DOTALL)
                    if km:
                        keys[km.group(1)] = km.group(2).strip()
                t = keys.get("t", "").strip('"')
                line = s[:m.start()].count("\n") + 1
                for k in keys:
                    sends.setdefault(t, {}).setdefault(k, []).append(f"{p}:{line}")
    return sends


def dcs_reads(lua):
    def fields(body):
        return set(re.findall(r"\bm\.(\w+)", body)) | set(re.findall(r'\bm\["(\w+)"\]', body))
    # helpers that take the message: their reads count for every handler that calls them
    helpers = {}
    for m in re.finditer(r"^(?:local )?function ([\w.]+)\(m\b[^)]*\)(.*?)^end", lua, re.DOTALL | re.MULTILINE):
        if not m.group(1).startswith("C."):
            helpers[m.group(1)] = fields(m.group(2))
    bodies = {m.group(1): m.group(2) for m in re.finditer(r"^(?:local )?function ([\w.]+)\(m\b[^)]*\)(.*?)^end", lua, re.DOTALL | re.MULTILINE)}

    def closure(body, seen):
        r = fields(body)
        for h in helpers:
            if h not in seen and re.search(r"\b" + re.escape(h) + r"\(m\b", body):
                r |= closure(bodies[h], seen | {h})
        return r
    reads = {}
    for m in re.finditer(r"^function C\.(\w+)\(m\)(.*?)^end", lua, re.DOTALL | re.MULTILINE):
        reads[m.group(1)] = closure(m.group(2), set())
    needs = {}
    nm = re.search(r"local NEEDS = \{(.*?)\n\}", lua, re.DOTALL)
    if nm:
        for t, ks in re.findall(r"(\w+) = \{([^}]*)\}", nm.group(1)):
            needs[t] = set(re.findall(r'"(\w+)"', ks))
    return reads, needs


# ------------------------------------------------------------------ DCS -> DLL
def rust_dcs_structs(rs):
    body = rs[rs.index("pub enum DcsMsg {"):]
    body = body[:body.index("\n}\n")]
    out = {}
    for m in re.finditer(r"^    (\w+) \{(.*?)\},?\s*$", body, re.DOTALL | re.MULTILINE):
        name, fields = m.group(1).lower(), m.group(2)
        fields = re.sub(r"///[^\n]*", "", fields)
        req, opt = set(), set()
        for fm in re.finditer(r"((?:#\[serde\([^)]*\)\]\s*)*)(\w+)\s*:\s*([^,]+)", fields):
            attrs, fname, ftype = fm.group(1), fm.group(2), fm.group(3).strip()
            ren = re.search(r'rename\s*=\s*"(\w+)"', attrs)
            key = ren.group(1) if ren else fname
            (opt if ("default" in attrs or ftype.startswith("Option")) else req).add(key)
        out[name] = (req, opt)
    return out


def lua_emits(lua, export):
    sent = {}
    for m in re.finditer(r"B\.emit\(\{\s*t\s*=\s*\"(\w+)\"(.*?)\}\)", lua, re.DOTALL):
        keys = set(re.findall(r"(?:^|,)\s*(\w+)\s*=", m.group(2)))
        sent.setdefault(m.group(1), set()).update(keys | {"seq", "ts"})   # emit() adds seq and ts
    for m in re.finditer(r"'\{\"t\":\"(\w+)\"(.*?)\}'", export):
        sent.setdefault(m.group(1), set()).update(set(re.findall(r'"(\w+)":', m.group(2))))
    # the optional pieces the export appends to a jet message: ',"gaz":%s,"gel":%s' ...
    for piece in re.findall(r"string\.format\('(,\"[^']*)'", export):
        sent.setdefault("jet", set()).update(re.findall(r'"(\w+)":', piece))
    return sent


def main():
    lua = read("dcs/bridge_ms.lua")
    export = read("dcs/Scripts/ArmaBridgeExport.lua")
    rs = read("core/src/messages.rs")

    # Arma -> DLL -> DCS
    sends = arma_sends()
    reads, needs = dcs_reads(lua)
    rename = {"x": "lat", "y": "lon", "lx": "llat", "ly": "llon"}
    arma_types = set(re.findall(r'"(\w+)"', re.search(r"const ARMA_TYPES: &\[&str\] = &\[(.*?)\];", rs).group(1)))
    for t, keys in sorted(sends.items()):
        if t not in arma_types:
            errors.append(f"Arma sends t={t} ({next(iter(keys.values()))[0]}) but the DLL refuses that type")
            continue
        got = {rename.get(k, k) for k in keys} | {"seq", "ts"}
        r = reads.get(t)
        if r is None:
            if t != "hb":
                errors.append(f"Arma sends t={t} but DCS has no handler C.{t}")
            continue
        for k in sorted(needs.get(t, set()) - got):
            errors.append(f"t={t}: DCS needs '{k}' but Arma never sends it ({keys['t'][0]})")
        for k in sorted(r - got - {"t"}):
            if (t, k) not in KNOWN:
                warnings.append(f"t={t}: DCS reads m.{k}, Arma never sends it (fine only if optional)")
        for k in sorted(got - r - {"t", "seq", "ts"}):
            if (t, k) in KNOWN:
                continue
            warnings.append(f"t={t}: Arma sends '{k}' ({keys.get(k, keys.get({v: k for k, v in rename.items()}.get(k, k), ['?']))[0]}), DCS never reads it")
    for t in sorted(set(reads) - set(sends) - {"hb"}):
        if t not in ("static", "unit", "unitgone") or "bridge_fnc_unitKind" in read("arma/bridge/bridge_init.sqf"):
            warnings.append(f"DCS handles t={t} but no Arma call site sends it")

    # DCS -> DLL
    structs = rust_dcs_structs(rs)
    sent = lua_emits(lua, export)
    for t, keys in sorted(sent.items()):
        if t not in structs:
            errors.append(f"DCS sends t={t} but the DLL has no such message")
            continue
        req, opt = structs[t]
        for k in sorted(req - keys):
            errors.append(f"t={t}: the DLL requires '{k}', DCS never sends it (every {t} would be refused)")
        for k in sorted(keys - req - opt - {"t"}):
            warnings.append(f"t={t}: DCS sends '{k}', the DLL ignores it")
    for t in sorted(set(structs) - set(sent)):
        warnings.append(f"the DLL accepts t={t} but neither DCS script sends it")

    for w in warnings:
        print("warn: ", w)
    for e in errors:
        print("ERROR:", e)
    return 1 if (errors or warnings) else 0


if __name__ == "__main__":
    sys.exit(main())

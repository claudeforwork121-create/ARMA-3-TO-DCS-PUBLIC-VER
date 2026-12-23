import re, sys, subprocess, collections
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
from sqf_case import strip
EXT = re.compile(r"^(bis_|ace_|cba_|a3a_|ctab|acre|tfar|rhs|bce_|zen_|achilles|lambs|vcm|grad_|uns_|ws_|ui_|cup_|kat_|ais_|hal_|brm_|diwako|acex_|bnae|pir_|ires_|hlc_|niarms|ffaa|a3u_|bin_|vn_)", re.I)
for repo in sys.argv[1:]:
    files = subprocess.run(["git","-C",repo,"ls-files","*.sqf","*.cpp","*.hpp","*.ext"],capture_output=True,text=True).stdout.split()
    defs = collections.defaultdict(set); uses = collections.defaultdict(set)
    for f in files:
        raw = open(f"{repo}/{f}",encoding="utf-8",errors="replace").read()
        src = strip(raw)
        for m in re.finditer(r"(?<![\w\"])([A-Za-z]\w*_fnc_\w+)\s*=", src): defs[m.group(1).lower()].add(f)
        for m in re.finditer(r"setVariable\s*\[\s*\"([A-Za-z]\w*_fnc_\w+)\"", raw): defs[m.group(1).lower()].add(f)
        for m in re.finditer(r"(?<![\w\"])([A-Za-z]\w*_fnc_\w+)", src): uses[m.group(1).lower()].add(f)
        for m in re.finditer(r"\"([A-Za-z]\w*_fnc_\w+)\"", raw): uses[m.group(1).lower()].add(f)
        # CfgFunctions: class TAG { tag="X"; class cat { class name {...} } }
        if f.endswith(".cpp"):
            for m in re.finditer(r"tag\s*=\s*\"(\w+)\"", raw):
                tag = m.group(1)
                for n in re.finditer(r"class\s+(\w+)\s*\{\s*(?:pre|post)Init", raw): defs[f"{tag}_fnc_{n.group(1)}".lower()].add(f)
    print("==", repo.split("/")[-1])
    for u, fs in sorted(uses.items()):
        if u not in defs and not EXT.match(u): print("  used, never defined:", u, sorted(fs)[:4])
    for d, fs in sorted(defs.items()):
        if len(uses[d] - fs) == 0 and sum(1 for f in fs for _ in [0]) and not any(True for f in uses[d] if f not in fs):
            # used only in its own file: count occurrences beyond the definition
            n = sum(len(re.findall(re.escape(d), open(f"{repo}/{f}",encoding="utf-8",errors="replace").read(), re.I)) for f in fs)
            if n <= 1: print("  defined, never used:", d, sorted(fs))

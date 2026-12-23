import re, sys, subprocess, collections
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
from sqf_case import strip
MAGIC = {"_x","_y","_this","_foreachindex","_thiseventhandler","_thisargs","_thisscript","_thisfsm","_exception","_fnc_scriptname","_fnc_scriptnameparent","_time","_thisscriptedeventhandler"}
for repo in sys.argv[1:]:
    files = subprocess.run(["git","-C",repo,"ls-files","*.sqf"],capture_output=True,text=True).stdout.split()
    for f in files:
        raw = open(f"{repo}/{f}", encoding="utf-8", errors="replace").read()
        code = strip(raw)
        decl = set(m.group(1).lower() for m in re.finditer(r'"(_\w+)"', raw))
        decl |= set(m.group(1).lower() for m in re.finditer(r"private\s+(_\w+)", code))
        decl |= set(m.group(1).lower() for m in re.finditer(r"(?<![\w.])(_\w+)\s*=(?!=)", code))
        uses = collections.Counter(m.group().lower() for m in re.finditer(r"(?<![\w\"])_\w+", code))
        for n, c in uses.items():
            if n in MAGIC: continue
            if n not in decl: print(f"{repo.split('/')[-1]}:{f}: read, never set: {n} ({c}x)")
            elif c == 1: print(f"{repo.split('/')[-1]}:{f}: set, never read: {n}")

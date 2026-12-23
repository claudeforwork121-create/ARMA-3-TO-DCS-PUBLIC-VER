import re, os, subprocess, sys, urllib.parse
for repo in sys.argv[1:]:
    files = subprocess.run(["git","-C",repo,"ls-files","*.md"],capture_output=True,text=True).stdout.split("\n")
    allf = set(subprocess.run(["git","-C",repo,"ls-files"],capture_output=True,text=True).stdout.split("\n"))
    dirs = set(os.path.dirname(f) for f in allf)
    for f in [x for x in files if x]:
        s = open(f"{repo}/{f}", encoding="utf-8").read()
        s = re.sub(r"```.*?```", "", s, flags=re.S)
        for m in re.finditer(r"\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)", s):
            t = m.group(1)
            if re.match(r"[a-z]+:", t) or t.startswith("#"): continue
            t = urllib.parse.unquote(t.split("#")[0])
            if not t: continue
            p = os.path.normpath(os.path.join(os.path.dirname(f), t))
            if p not in allf and p not in dirs:
                print(f"{repo.split('/')[-1]}:{f}: broken link -> {m.group(1)}")
        # backticked repo paths like `tools/foo.py`
        for m in re.finditer(r"`((?:arma|tools|dcs|voice|core|extension|docs|install|phase0|dev|config|mod|missions|training)/[\w./ -]+?\.(?:py|sqf|lua|ps1|rs|md|json|bat|sh|cpp|hpp))`", s):
            if m.group(1) not in allf: print(f"{repo.split('/')[-1]}:{f}: missing file named -> {m.group(1)}")

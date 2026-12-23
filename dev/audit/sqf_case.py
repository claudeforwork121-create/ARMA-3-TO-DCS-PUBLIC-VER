import re, sys, subprocess, collections
def strip(src):
    out=[];i=0;n=len(src)
    while i<n:
        c=src[i]
        if src.startswith("//",i):
            j=src.find("\n",i); i=n if j<0 else j; continue
        if src.startswith("/*",i):
            j=src.find("*/",i+2); i=n if j<0 else j+2; continue
        if c in "\"'":
            j=i+1
            while j<n:
                if src[j]==c:
                    if j+1<n and src[j+1]==c: j+=2; continue
                    break
                j+=1
            out.append(" "*(j+1-i)) if False else out.append(c+c); i=j+1; continue
        out.append(c); i+=1
    return "".join(out)
if __name__ == "__main__":
    for repo in sys.argv[1:]:
      files=subprocess.run(["git","-C",repo,"ls-files","*.sqf"],capture_output=True,text=True).stdout.split()
      for f in files:
          src=open(f"{repo}/{f}",encoding="utf-8",errors="replace").read()
          code=strip(src)
          names=collections.defaultdict(set)
          for m in re.finditer(r"\b_[A-Za-z0-9_]+\b",code): names[m.group().lower()].add(m.group())
          # also params names in strings
          for m in re.finditer(r'"(_[A-Za-z0-9_]+)"',src): names[m.group(1).lower()].add(m.group(1))
          for k,v in names.items():
              if len(v)>1: print(f"{repo.split('/')[-1]}:{f}: {sorted(v)}")

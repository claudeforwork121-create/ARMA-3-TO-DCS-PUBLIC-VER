#!/bin/sh
# Static checks from the 22 Dec 2026 audit. Run from the repo root: sh dev/audit/run_all.sh
# Each prints nothing when clean. Exit code 1 if the case-clash check finds anything (the one CI enforces).
here=$(dirname "$0")
echo "== SQF variables that differ only by case (SQF ignores case: these overwrite each other)"
out=$(python3 "$here/sqf_case.py" .); echo "$out"
echo "== SQF functions used but never defined"
python3 "$here/sqf_fnc.py" . | grep "never defined"
echo "== SQF locals read but never set (typos)"
python3 "$here/sqf_locals.py" . | grep "read, never set"
echo "== broken links in the docs"
python3 "$here/links.py" . | grep -v "apex-edit\|ARMA.md\|ops_graphics.py --transform"
echo "== bridge message contract (Arma <-> DLL <-> DCS field by field)"
python3 "$here/contract.py" . || contract_bad=1
[ -z "$out" ] && [ -z "$contract_bad" ]

#!/usr/bin/env bash
# Build SQF-VM (github.com/SQFvm/runtime) for the offline Arma script tests in arma/bridge/tests.
#   dev/build_sqfvm.sh [dir]        -> prints the path of the sqfvm binary on its last line
# Pinned to one commit so the tests don't change under us. Two fixes for newer GCC: a missing
# include (to_data<bool> is declared in d_boolean.h) and the -Wchanges-meaning error in the
# generated parser. Needs git, cmake, ninja (or make) and a C++17 compiler. About 10 minutes.
set -euo pipefail
COMMIT=e116c84a3f1e78e9a608f0de2894e98ac2c12a7a
DIR="${1:-${TMPDIR:-/tmp}/sqfvm}"
if [ -x "$DIR/build/sqfvm" ]; then echo "$DIR/build/sqfvm"; exit 0; fi
rm -rf "$DIR"
git clone --quiet https://github.com/SQFvm/runtime "$DIR"
git -C "$DIR" checkout --quiet "$COMMIT"
git -C "$DIR" submodule update --init --recursive --depth 1 --quiet || true
f="$DIR/src/operators/ops_events.cpp"
grep -q 'd_boolean.h' "$f" || sed -i '0,/#include/s//#include "..\/runtime\/d_boolean.h"\n#include/' "$f"
gen=Ninja; command -v ninja >/dev/null || gen="Unix Makefiles"
cmake -S "$DIR" -B "$DIR/build" -G "$gen" -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_FLAGS="-fpermissive -Wno-changes-meaning" >/dev/null
cmake --build "$DIR/build" --target sqfvm -j "$(nproc)" >/dev/null
echo "$DIR/build/sqfvm"

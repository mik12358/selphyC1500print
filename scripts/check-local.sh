#!/bin/bash
# What can be checked without a Mac, before pushing: the colour core and its tests, the Python
# validation tools, the translation table and the facts kept in more than one place.
# Needs CMake, a C compiler and Python 3 with numpy, pillow, scipy and tifffile.
#   scripts/check-local.sh          (PYTHON=/path/to/python to choose the interpreter)
set -euo pipefail
cd "$(dirname "$0")/.."
python="${PYTHON:-python3}"

echo "== colour core"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release > /dev/null
cmake --build build -j > /dev/null
ctest --test-dir build --output-on-failure | tail -n 3

echo "== translations"
"$python" scripts/check-translations.py

echo "== consistency"
"$python" scripts/check-consistency.py
"$python" scripts/make-whats-new.py --check

echo "== Python validation tools"
SELPHY_CORE_LIB="$PWD/build/libselphy_core_shared.so" "$python" -W ignore -m unittest discover -s validation/tests 2>&1 | tail -n 3

echo "All local checks passed."

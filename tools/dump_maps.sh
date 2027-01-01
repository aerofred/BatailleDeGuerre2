#!/bin/sh
# Compile tools/dump_maps.cpp contre les sources de BattleOfDuty (dossier voisin, non modifie) et ecrit
# tools/plans/*.json et *.bin. A relancer seulement si les plans de BattleOfDuty changent.
#   sh tools/dump_maps.sh [chemin de BattleOfDuty]
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
BOD=${1:-$HERE/../../BattleOfDuty}
OUT=${TMPDIR:-/tmp}/bdg2_dump_maps
g++ -std=c++20 -O2 -I"$BOD/src" -o "$OUT" "$HERE/dump_maps.cpp" \
    "$BOD/src/game/Map.cpp" "$BOD/src/game/MapHarbor.cpp" "$BOD/src/game/MapSummit.cpp" "$BOD/src/game/MapValley.cpp" \
    "$BOD/src/game/MapLighting.cpp" "$BOD/src/game/Nav.cpp" "$BOD/src/game/Cableway.cpp" "$BOD/src/game/Vehicles.cpp"
"$OUT" "$HERE/plans"

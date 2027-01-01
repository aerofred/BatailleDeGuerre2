#!/bin/sh
# Lance Bataille de Guerre 2 sur le Mac (ou sous Linux) depuis les sources : Godot 4.8 dans /Applications,
# ou son chemin dans la variable GODOT. Les options apres le nom passent au jeu :
#   sh jouer.sh --solo --mode=tdm --bots=11
GODOT="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
if [ ! -x "$GODOT" ]; then
    GODOT="$(command -v godot || true)"
fi
if [ -z "$GODOT" ] || [ ! -x "$GODOT" ]; then
    echo "Godot introuvable : l'installer dans /Applications, ou donner son chemin dans la variable GODOT."
    exit 1
fi
exec "$GODOT" --path "$(dirname "$0")/game" -- "$@"

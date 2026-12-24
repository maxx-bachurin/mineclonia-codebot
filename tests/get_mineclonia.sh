#!/usr/bin/env bash
# Downloads a pinned Mineclonia from ContentDB into the given directory, as <directory>/mineclonia. Used by the automatic tests.
set -eu
dir=$1; release=${MINECLONIA_RELEASE:-39595}
mkdir -p "$dir/unpacked"
curl -fsSL --retry 3 -o "$dir/game.zip" "https://content.luanti.org/packages/ryvnf/mineclonia/releases/$release/download/"
unzip -q "$dir/game.zip" -d "$dir/unpacked"
conf=$(find "$dir/unpacked" -maxdepth 2 -name game.conf | head -1)
mv "$(dirname "$conf")" "$dir/mineclonia"
test -f "$dir/mineclonia/game.conf"

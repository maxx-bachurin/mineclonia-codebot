#!/usr/bin/env bash
# Builds the release archive from HEAD as ContentDB does, checks its content and runs the suite on it.
# Usage: tests/release.sh [archive to keep.zip]
set -u
root=$(cd "$(dirname "$0")/.." && pwd); cd "$root" || exit 1
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; bad=0
fail() { echo "FAIL release: $*"; bad=1; }
git archive --format=zip --prefix=codebot/ -o "$t/codebot.zip" HEAD || exit 1
(cd "$t" && python3 -m zipfile -e codebot.zip .) || exit 1
m=$t/codebot
for f in init.lua mod.conf settingtypes.txt README.md CHANGELOG.md LICENSE.txt LICENSE-media.md locale/codebot.ru.tr web/index.html web/definitions.js web/text.js web/hints.js web/blockly/blockly.min.js web/blockly/LICENSE web/blockly/ORIGIN.md; do [ -f "$m/$f" ] || fail "$f is missing"; done
for f in "$m"/*; do case "$(basename "$f")" in
	init.lua|mod.conf|settingtypes.txt|README.md|CHANGELOG.md|LICENSE.txt|LICENSE-media.md|locale|src|textures|web|screenshot.png) ;;
	*) fail "$(basename "$f") does not belong into the archive";;
esac; done
[ -z "$(find "$m" -name '.*')" ] || fail "hidden files"
for f in "$m"/textures/*; do grep -qF "\`textures/$(basename "$f")\`" "$m/LICENSE-media.md" || fail "$(basename "$f") is not in LICENSE-media.md"; done
grep -oE '`textures/[^`]+`' "$m/LICENSE-media.md" | tr -d '`' | while read -r f; do [ -f "$m/$f" ] || echo "FAIL release: $f is listed but missing"; done | grep . && bad=1
for f in "$m"/init.lua "$m"/src/*.lua "$m"/web/*.js "$m"/web/*.css "$m"/web/*.html; do head -3 "$f" | grep -q 'SPDX-License-Identifier: GPL-3.0-or-later' || fail "$(basename "$f") has no licence line"; done
grep -oE '^codebot_[a-z_]+' "$m/settingtypes.txt" | while read -r s; do grep -qF "\`$s\`" "$m/README.md" || echo "FAIL release: setting $s is not in the README"; done | grep . && bad=1
[ -z "$(find "$m/web" -name '*.map')" ] || fail "source maps"
grep -rnE '/home/[a-z]' "$m" && fail "local paths"
python3 - "$root/.cdb.json" "$m/textures" <<'P' || fail "see above"
import json, os, subprocess, sys, tempfile, shutil
json.load(open(sys.argv[1]))
root = os.path.dirname(sys.argv[1])
with tempfile.TemporaryDirectory() as t:
	shutil.copytree(os.path.join(root, "tools"), os.path.join(t, "tools")); os.mkdir(os.path.join(t, "textures"))
	subprocess.run([sys.executable, "tools/make_textures.py"], cwd=t, check=True, stdout=subprocess.DEVNULL)
	same = all(open(os.path.join(t, "textures", f), "rb").read() == open(os.path.join(sys.argv[2], f), "rb").read() for f in os.listdir(sys.argv[2]))
	if not same: print("textures differ from those that the script draws")
	sys.exit(0 if same else 1)
P
echo "archive: $(stat -c %s "$t/codebot.zip") bytes, $(find "$m" -type f | wc -l) files"
"$root/tests/check_runtime.sh" "$m" || bad=1
cp -r "$root/tests" "$m/tests"; "$m/tests/run.sh" || bad=1
if [ -n "${1:-}" ] && [ $bad = 0 ]; then
	cp "$t/codebot.zip" "$1" || fail "could not save $1"
fi
[ $bad = 0 ] && echo "release: ok"
exit $bad

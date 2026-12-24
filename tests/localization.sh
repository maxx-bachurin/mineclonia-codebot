#!/usr/bin/env bash
# Isolated-copy tests for translation portability (SPEC 7.14). The synthetic de pack is copied only here.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
copy=$(mktemp -d "${TMPDIR:-/tmp}/codebot-locales.XXXXXX"); trap 'rm -rf "$copy"' EXIT
bad=0; fail() { echo "FAIL locale: $*"; bad=1; }
mkdir -p "$copy/web"
(cd "$root" && tar --exclude=.git -cf - .) | (cd "$copy" && tar -xf -) || { echo "FAIL locale: copy failed"; exit 1; }
mkdir -p "$copy/locale/web"
cp "$root/tests/locale_fixture/locale/web/de.json" "$copy/locale/web/de.json"
cp "$root/tests/locale_fixture/locale/codebot.de.tr" "$copy/locale/codebot.de.tr"
cp "$root/tests/locale_fixture/locale/codebot_place.de.tr" "$copy/locale/codebot_place.de.tr"
cp "$root/tests/locale_fixture/locale/web/pt_BR.json" "$copy/locale/web/pt_BR.json"
cp "$root/tests/locale_fixture/locale/codebot.pt_BR.tr" "$copy/locale/codebot.pt_BR.tr"
cp "$root/tests/locale_fixture/locale/codebot_place.pt_BR.tr" "$copy/locale/codebot_place.pt_BR.tr"
# Baseline files without the fixture, for source-diff checks.
before=$(cd "$copy" && find . -type f ! -path './locale/*' ! -path './web/locales/*' ! -name '*.log' -print0 | sort -z | xargs -0 sha256sum)
# Existing maintenance export also generates deterministic locale assets in the copy.
(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/export.log" 2>&1 || { cat "$copy/export.log"; fail "generator/export failed"; }
grep -aE '^(FAIL|SUMMARY)' "$copy/export.log" || true
for f in web/locales/index.js web/locales/en.js web/locales/ru.js web/locales/de.js web/locales/pt_BR.js; do [ -f "$copy/$f" ] || fail "generated asset missing: $f"; done
if [ -f "$copy/web/locales/index.js" ]; then
	tags=$(grep -oE '"(de|en|pt_BR|ru)"' "$copy/web/locales/index.js" | tr -d '"' | uniq | tr '\n' ' ')
	[ "$tags" = "de en pt_BR ru " ] || fail "index is not sorted de,en,pt_BR,ru: $tags"
fi
# Generated changes are limited to locale source data and generated web assets.
after=$(cd "$copy" && find . -type f ! -path './locale/*' ! -path './web/locales/*' ! -name '*.log' -print0 | sort -z | xargs -0 sha256sum)
[ "$before" = "$after" ] || fail "adding the test pack changed tracked files outside locale/ and web/locales/"
# Deterministic regeneration: a second export leaves every generated file unchanged.
gen1=$(cd "$copy" && find web/locales -type f -print0 2>/dev/null | sort -z | xargs -0 sha256sum)
(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/export2.log" 2>&1 || { cat "$copy/export2.log"; fail "second export failed"; }
gen2=$(cd "$copy" && find web/locales -type f -print0 2>/dev/null | sort -z | xargs -0 sha256sum)
[ "$gen1" = "$gen2" ] || fail "generator output is not deterministic"
# Stale output detection: corrupting a generated asset makes the normal check fail; export restores it.
if [ -f "$copy/web/locales/de.js" ]; then
	cp "$copy/web/locales/de.js" "$copy/de.js.good"
	printf '\n// stale test marker\n' >> "$copy/web/locales/de.js"
	(cd "$copy" && tests/run.sh "web: definitions") > "$copy/stale.log" 2>&1
	stale_rc=$?
	[ $stale_rc -ne 0 ] || fail "default web: definitions accepted a stale web/locales/de.js"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/restore.log" 2>&1 || { cat "$copy/restore.log"; fail "export did not restore the stale locale asset"; }
	cmp -s "$copy/de.js.good" "$copy/web/locales/de.js" || fail "export did not rewrite the stale asset"
	rm -f "$copy/de.js.good"
fi
# A malformed source pack is rejected with a useful diagnostic and the export remains usable.
if [ -f "$copy/locale/web/de.json" ]; then
	cp "$copy/locale/web/de.json" "$copy/de.json.good"
	printf '{ not valid JSON\n' > "$copy/locale/web/de.json"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/badpack.log" 2>&1
	badpack_rc=$?
	[ $badpack_rc -ne 0 ] || fail "generator accepted malformed locale/web/de.json"
	grep -qiE 'de\.json|invalid|json|locale' "$copy/badpack.log" || fail "malformed pack diagnostic does not name the source or error"
	cp "$copy/de.json.good" "$copy/locale/web/de.json"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/reexport.log" 2>&1 || { cat "$copy/reexport.log"; fail "export after malformed pack failed"; }
	rm -f "$copy/de.json.good"
fi
# Generated English pack must stay English-only and contain no Russian from language_ru.
if [ -f "$copy/web/locales/en.js" ]; then
	grep -q 'language_ru' "$copy/web/locales/en.js" && fail "en.js repeats Russian language labels"
	grep -q 'Русский' "$copy/web/locales/en.js" && fail "en.js contains Russian text"
fi
# The editor runtime must not hard-code the synthetic test language.
if grep -Eq '"de"|de-DE' "$copy/web/app.js" "$copy/web/text.js" "$copy/web/hints.js" "$copy/web/history.js"; then
	fail "editor runtime hard-codes the synthetic test de language"
fi
# Mineclonia item translations fill the locale script when the pack has no items, with overrides winning.
if [ -f "$copy/locale/web/ru.json" ]; then
	cp "$copy/locale/web/ru.json" "$copy/ru.json.good"
	printf '{"name":"Русский"}\n' > "$copy/locale/web/ru.json"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/ruitems.log" 2>&1 || { cat "$copy/ruitems.log"; fail "export with a minimal ru.json failed"; }
	grep -q '"mcl_core:stone":"Камень"' "$copy/web/locales/ru.js" || fail "ru.js did not fill Mineclonia Russian item names without data.items"
	cp "$copy/ru.json.good" "$copy/locale/web/ru.json"
	rm -f "$copy/ru.json.good"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/ruitems2.log" 2>&1 || { cat "$copy/ruitems2.log"; fail "export after restoring ru.json items failed"; }
fi
# Generator rejects invalid tags, collisions, missing en and lost placeholders.
check_bad_export() {
	local what=$1 pat=$2
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/negative.log" 2>&1
	local rc=$?
	[ $rc -ne 0 ] || fail "generator accepted $what"
	grep -qiE "$pat" "$copy/negative.log" || fail "$what diagnostic is missing or unclear"
}
cp "$copy/locale/web/pt_BR.json" "$copy/locale/web/bad!.json"
check_bad_export "an invalid language filename" 'bad|invalid|tag|locale'
rm -f "$copy/locale/web/bad!.json"
cp "$copy/locale/web/pt_BR.json" "$copy/locale/web/pt-BR.json"
check_bad_export "colliding pt-BR and pt_BR tags" 'collision|duplicate|pt[-_]br|tag'
rm -f "$copy/locale/web/pt-BR.json"
mv "$copy/locale/web/en.json" "$copy/en.json.good"
check_bad_export "a missing en pack" 'en\b|english|missing|required'
mv "$copy/en.json.good" "$copy/locale/web/en.json"
cp "$copy/locale/web/ru.json" "$copy/ru.json.good"
sed -i '/"connected_to":/s/{name}//' "$copy/locale/web/ru.json"
cmp -s "$copy/locale/web/ru.json" "$copy/ru.json.good" && fail "negative placeholder test did not change connected_to"
check_bad_export "a lost {name} placeholder in connected_to" 'placeholder|connected_to|\{name\}'
cp "$copy/ru.json.good" "$copy/locale/web/ru.json"
rm -f "$copy/ru.json.good"
cp "$copy/locale/codebot.de.tr" "$copy/de.tr.good"
sed -i 's/move {dir} {n}=gehe {dir} {n}/move {dir} {n}=gehe {n}/' "$copy/locale/codebot.de.tr"
check_bad_export "a lost {dir} placeholder in move" 'placeholder|move|\{dir\}'
cp "$copy/de.tr.good" "$copy/locale/codebot.de.tr"
rm -f "$copy/de.tr.good"
cp "$copy/locale/web/pt_BR.json" "$copy/pt_BR.json.good"
sed -i '/"history_blocks_two":/s/{n}//' "$copy/locale/web/pt_BR.json"
cmp -s "$copy/locale/web/pt_BR.json" "$copy/pt_BR.json.good" && fail "negative history_blocks_two test did not change the pack"
check_bad_export "a lost {n} placeholder in history_blocks_two" 'placeholder|history_blocks_two|\{n\}'
cp "$copy/pt_BR.json.good" "$copy/locale/web/pt_BR.json"
rm -f "$copy/pt_BR.json.good"
(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/afternegative.log" 2>&1 || { cat "$copy/afternegative.log"; fail "export after negative generator checks failed"; }
# A failed export must leave all prepared assets and unrelated JS untouched; write errors must affect the exit code.
asset_sum() { (cd "$copy/web/locales" && sha256sum *.js 2>/dev/null | sort); }
printf 'window.__keep = true;\n' > "$copy/web/locales/custom.js"
assets_before=$(asset_sum)
cp "$copy/locale/web/de.json" "$copy/de.json.good"
printf '{broken export\n' > "$copy/locale/web/de.json"
(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/fail-export.log" 2>&1
fail_rc=$?
[ $fail_rc -ne 0 ] || fail "failed export returned success"
[ "$(asset_sum)" = "$assets_before" ] || fail "failed export changed or removed prepared locale assets"
[ -f "$copy/web/locales/custom.js" ] || fail "failed export removed an unrelated JS file"
cp "$copy/de.json.good" "$copy/locale/web/de.json"; rm -f "$copy/de.json.good"
(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/reexport2.log" 2>&1 || { cat "$copy/reexport2.log"; fail "export after failed export failed"; }
: > "$copy/blockedfile"
(cd "$copy" && WEB_DEFS="$copy/blockedfile/definitions.js" tests/run.sh "web: definitions") > "$copy/writefail.log" 2>&1
write_rc=$?
[ $write_rc -ne 0 ] || fail "export write failure returned success"
[ "$(asset_sum)" = "$assets_before" ] || fail "write-failed export changed or removed prepared locale assets"
[ -f "$copy/web/locales/custom.js" ] || fail "write-failed export removed an unrelated JS file"
rm -f "$copy/blockedfile" "$copy/web/locales/custom.js"
# A string map with a key named list and the other translations stay an object in generated JS.
if [ -f "$copy/locale/web/de.json" ]; then
	cp "$copy/locale/web/de.json" "$copy/de.json.good"
	sed -i '/"text": {/a\    "list": "Liste (Test)",' "$copy/locale/web/de.json"
	cmp -s "$copy/locale/web/de.json" "$copy/de.json.good" && fail "list-key test did not change de.json"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/list-export.log" 2>&1 || { cat "$copy/list-export.log"; fail "export with a string key named list failed"; }
	grep -q 'window\.CODEBOT_TEXT\["de"\]={' "$copy/web/locales/de.js" || fail "generated de text is not an object with a list key"
	grep -q '"list":"Liste (Test)"' "$copy/web/locales/de.js" || fail "generated de text lost the list key"
	grep -q '"copy":"Für das Spiel kopieren"' "$copy/web/locales/de.js" || fail "generated de text lost other translations with a list key"
	grep -q '"history_empty":"Noch keine Geschichte\."' "$copy/web/locales/de.js" || fail "generated de text lost history translations with a list key"
	unknown_diag=$(grep -acE 'de\.json.*text\.list|text\.list.*de\.json' "$copy/list-export.log" || true)
	[ "$unknown_diag" -eq 1 ] || fail "export reported text.list in de.json $unknown_diag times, want one diagnostic"
	cp "$copy/de.json.good" "$copy/locale/web/de.json"
	rm -f "$copy/de.json.good"
	(cd "$copy" && WEB_DEFS="web/definitions.js" tests/run.sh "web: definitions") > "$copy/list-restore.log" 2>&1 || { cat "$copy/list-restore.log"; fail "export after list-key check failed"; }
fi

browsers=${BROWSERS:-"firefox google-chrome"}
# Lua side with the synthetic .tr files loaded by the engine.
(cd "$copy" && SYNTHETIC_LOCALE=true tests/run.sh "locale:") > "$copy/lua.log" 2>&1 || { tail -40 "$copy/lua.log"; fail "Lua synthetic locale tests failed"; }
grep -aE '^(FAIL|SUMMARY)' "$copy/lua.log" || true
# Browser HTTP tests in both installed browsers.
(cd "$copy" && TEST_PAGE=test_locales.html BROWSERS="$browsers" tests/web/run.py "locale:") > "$copy/http.log" 2>&1 || { tail -50 "$copy/http.log"; fail "browser HTTP locale tests failed"; }
grep -aE '^(FAIL|SUMMARY)' "$copy/http.log" || true
# Broken and missing selected packs must leave an English editor with the workspace intact.
if [ -f "$copy/web/locales/de.js" ]; then
	cp "$copy/web/locales/de.js" "$copy/de.js.good"
	printf 'throw new Error("broken locale pack");\n' > "$copy/web/locales/de.js"
	(cd "$copy" && TEST_PAGE=test_locales.html BROWSERS="$browsers" tests/web/run.py "locale: fallback") > "$copy/broken.log" 2>&1 || { tail -30 "$copy/broken.log"; fail "broken pack fallback failed"; }
	rm -f "$copy/web/locales/de.js"
	(cd "$copy" && EXPECT_MISSING_PATH="/web/locales/de.js" TEST_PAGE=test_locales.html BROWSERS="$browsers" tests/web/run.py "locale: fallback") > "$copy/missing.log" 2>&1 || { tail -30 "$copy/missing.log"; fail "missing pack fallback failed"; }
	: > "$copy/web/locales/de.js"
	(cd "$copy" && TEST_PAGE=test_locales.html BROWSERS="$browsers" tests/web/run.py "locale: fallback") > "$copy/empty.log" 2>&1 || { tail -30 "$copy/empty.log"; fail "empty pack fallback failed"; }
	cp "$copy/de.js.good" "$copy/web/locales/de.js"
	rm -f "$copy/de.js.good"
fi
# File URL with a clean temporary profile: observe inserted scripts in Chrome before any page script runs.
if command -v google-chrome >/dev/null 2>&1 && [ -f "$copy/web/index.html" ]; then
obs=$(mktemp "${TMPDIR:-/tmp}/codebot-locale-observer.XXXXXX")
cat > "$obs" <<'HTML'
<script>(function(){
  var list=[];
  function rec(src){ if(!src || list.indexOf(src)>=0) return; list.push(src); document.documentElement.setAttribute("data-test-scripts", list.join("|")); }
  var ap=Node.prototype.appendChild;
  Node.prototype.appendChild=function(n){ if(n && n.nodeType===1 && n.tagName==="SCRIPT") rec(n.getAttribute("src")||n.src); return ap.apply(this,arguments); };
  var ib=Node.prototype.insertBefore;
  Node.prototype.insertBefore=function(n,r){ if(n && n.nodeType===1 && n.tagName==="SCRIPT") rec(n.getAttribute("src")||n.src); return ib.apply(this,arguments); };
  var ae=Element.prototype.append;
  Element.prototype.append=function(){ for(var i=0;i<arguments.length;i++){ var n=arguments[i]; if(n && n.nodeType===1 && n.tagName==="SCRIPT") rec(n.getAttribute("src")||n.src); } return ae.apply(this,arguments); };
  function scan(){ var ss=document.querySelectorAll("script[src]"); for(var i=0;i<ss.length;i++) rec(ss[i].getAttribute("src")||ss[i].src); }
  if(document.readyState==="loading") document.addEventListener("DOMContentLoaded", scan); else scan();
  function capture(){ try { document.documentElement.setAttribute("data-test-blockly-delete", (window.Blockly && window.Blockly.Msg && window.Blockly.Msg.DELETE_BLOCK) || ""); } catch(e) {} }
  setTimeout(capture, 1200); setInterval(capture, 500);
})();</script>
HTML
sed -i "/<meta charset=\"utf-8\">/r $obs" "$copy/web/index.html"
rm -f "$obs"
	profile=$(mktemp -d "${TMPDIR:-/tmp}/codebot-locales-profile.XXXXXX")
	dom=$(timeout 40 google-chrome --headless=new --disable-gpu --no-first-run --no-default-browser-check --disable-background-networking --user-data-dir="$profile" --virtual-time-budget=5000 --dump-dom "file://$copy/web/index.html#l=de" 2>/dev/null)
	rm -rf "$profile"
	echo "$dom" | grep -q 'Deutsch (Test)' || fail "file:// selector did not show the German pack"
	echo "$dom" | grep -qi 'kopieren' || fail "file:// page did not load German text"
	scripts=$(printf '%s' "$dom" | grep -o 'data-test-scripts="[^"]*"' | head -1)
	echo "$scripts" | grep -q 'locales/index' || fail "file:// did not load the locale index: $scripts"
	echo "$scripts" | grep -q 'locales/de' || fail "file:// did not load the German script: $scripts"
	echo "$scripts" | grep -q 'locales/ru' && fail "file:// loaded the unused Russian script: $scripts"
	echo "$scripts" | grep -q 'msg/ru' && fail "file:// loaded the unused Russian Blockly script: $scripts"
	# Russian on file URL: vendor Blockly messages must be active, not overwritten by the generated pack.
	profile=$(mktemp -d "${TMPDIR:-/tmp}/codebot-locales-profile.XXXXXX")
	rudom=$(timeout 40 google-chrome --headless=new --disable-gpu --no-first-run --no-default-browser-check --disable-background-networking --user-data-dir="$profile" --virtual-time-budget=6000 --dump-dom "file://$copy/web/index.html#l=ru" 2>/dev/null)
	rm -rf "$profile"
	echo "$rudom" | grep -q 'value="ru">Русский' || fail "file:// Russian selector did not show the Russian pack"
	echo "$rudom" | grep -Fq 'data-test-blockly-delete="Удалить блок"' || fail "file:// Russian Blockly DELETE_BLOCK is not Russian"
	rscripts=$(printf '%s' "$rudom" | grep -o 'data-test-scripts="[^"]*"' | head -1)
	echo "$rscripts" | grep -q 'locales/ru' || fail "file:// did not load the Russian script: $rscripts"
	echo "$rscripts" | grep -q 'msg/ru' || fail "file:// did not load the Russian Blockly vendor script: $rscripts"
	echo "$rscripts" | grep -q 'locales/de' && fail "file:// loaded German while Russian is selected: $rscripts"
fi
[ $bad = 0 ] && echo "locale: ok"
exit $bad

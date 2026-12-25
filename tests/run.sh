#!/usr/bin/env bash
# Runs the suite inside a throwaway headless Mineclonia server.
# Usage: tests/run.sh [name-filter]
# MINECLONIA names the directory of the game, LUANTI the server command, PORT the port,
# LUANTI_EXE names a client to run with --server, CODEBOT_TEST_MOD the mod directory to test.
# On Windows, LUANTI_EXE is the client in a portable installation's bin directory.
# TIMEOUT the seconds allowed for each of the two server starts. WEB_DEFS names a file that receives the
# generated web/definitions.js (with the filter "web: definitions"). DIRECT is for tests/web/direct.py.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
mod=${CODEBOT_TEST_MOD:-$root}
windows=false
case "$(uname -s)" in *_NT-*) windows=true ;; esac
worker_mode=${WORKER_TESTS:-}
if [ -z "$worker_mode" ]; then
	case "$(uname -s)-$(uname -m)" in
		Linux-x86_64)
			if getconf GNU_LIBC_VERSION >/dev/null 2>&1; then worker_mode=active
			else worker_mode=fallback; fi ;;
		*) worker_mode=fallback ;;
	esac
fi
case "$worker_mode" in active|fallback) ;; *) echo "FAIL: WORKER_TESTS must be active or fallback"; exit 1 ;; esac
links=$(find "$root" -type l -not -path "$root/.git/*")
[ -n "$links" ] && { echo "FAIL: symbolic links in the repository: $links"; exit 1; }
game=${MINECLONIA:-$HOME/.minetest/games/mineclonia}
u=$(mktemp -d "${DIRECT:-${TMPDIR:-/tmp}}/codebot.XXXXXX"); clean=("$u")
cleanup() { for d in "${clean[@]}"; do rm -rf "$d"; done; }
trap cleanup EXIT
# Luanti 5.18 resolves mod symlinks. The player mocks, probe and log checks
# need the actual Lua source paths to be under mods/codebot/.
stage_mods() {
	local mods=$1/mods
	mkdir -p "$mods/codebot" || return 1
	cp -R "$mod"/{init.lua,mod.conf,settingtypes.txt,src,locale,textures,web} "$mods/codebot/" || return 1
	# Keep shared browser fixtures inside the test mod's readable directory.
	cp -R "$root/tests/codebot_tests" "$mods/" || return 1
	cp "$root/tests/web"/{lua,vectors}.json "$mods/codebot_tests/" || return 1
	cp -R "$root/tests/codebot_singleplayer" "$mods/aaa_codebot_singleplayer"
}
stage_game() {
	if $windows; then
		# A run-in-place client reads games and mods next to bin, regardless of LUANTI_USER_PATH.
		if [ -n "${LUANTI_EXE:-}" ]; then
			cp -R "$(dirname "$LUANTI_EXE")/../." "$1/" || return 1
		fi
		cp -R "$game" "$1/games/mineclonia"
	else
		ln -s "$game" "$1/games/mineclonia"
	fi
}
run_luanti() (
	local profile=$1 exe=${LUANTI_EXE:-}
	shift
	if $windows; then
		if [ -n "$exe" ]; then exe="$profile/bin/${exe##*/}"; fi
		profile=$(cygpath -m "$profile") || exit 1
	else
		ulimit -f 204800
	fi
	export MINETEST_USER_PATH=$profile LUANTI_USER_PATH=$profile
	if [ -n "$exe" ]; then
		timeout -k 20 "${TIMEOUT:-600}" "$exe" --server "$@"
	else
		timeout -k 20 "${TIMEOUT:-600}" ${LUANTI:-luanti --server} "$@"
	fi
)
normalize_output() {
	if $windows; then
		tr -d '\r' < "$1/out.txt" > "$1/out.lf" && mv "$1/out.lf" "$1/out.txt"
	fi
}
mkdir -p "$u"/{games,mods,worlds/w}
stage_game "$u" || exit 1
stage_mods "$u" || exit 1
cat > "$u/worlds/w/world.mt" <<W
gameid = mineclonia
backend = dummy
player_backend = dummy
auth_backend = sqlite3
mod_storage_backend = sqlite3
load_mod_aaa_codebot_singleplayer = true
load_mod_codebot = true
load_mod_codebot_tests = true
W
cat > "$u/c.conf" <<W
mg_name = singlenode
mcl_singlenode_mapgen = false
server_announce = false
bind_address = 127.0.0.1
prometheus_listener_address = 127.0.0.1:$(( ${PORT:-31999} + 1000 ))
secure.trusted_mods = codebot
secure.http_mods = codebot_tests
codebot_local_port = $(( ${PORT:-31999} + 2000 ))
codebot_test_filter = ${1:-}
codebot_test_browser = ${DIRECT:+true}
codebot_local_share = ${SHARE:-off}
codebot_test_singleplayer = false
codebot_test_worker_mode = ${worker_mode}
codebot_test_synthetic_locale = ${SYNTHETIC_LOCALE:-false}
codebot_test_web_export = ${WEB_DEFS:+true}
W
boot() {
	# No file over 200 MB, so that an error in every step does not fill the disk.
	run_luanti "$u" --world "$u/worlds/w" --gameid mineclonia --config "$u/c.conf" \
		--port "${PORT:-31999}" --logfile "$u/log.txt" > "$u/out.txt" 2>&1
	local code=$?
	normalize_output "$u" || return 1
	if [[ $code = 124 || $code = 137 ]]; then echo "FAIL: stopped after ${TIMEOUT:-600} s"; return 1; fi
	if [ $code = 153 ]; then echo "FAIL: the log grew over 200 MB"; return 1; fi
	if [ $code -ne 0 ]; then echo "FAIL: server exited with code $code"; tail -30 "$u/out.txt"; return 1; fi
	grep -aE '^(FAIL|SUMMARY|NOTE )' "$u/out.txt"
	# Errors and warnings that name the mod count as failures, except those the tests provoke.
	grep -aE '(ERROR|WARNING)\[' "$u/out.txt" | grep -a 'mods/codebot/' && { echo "FAIL: codebot errors or warnings in the log"; return 1; }
	grep -aE 'codebot: .*callback failed' "$u/out.txt" | grep -av 'boom' && { echo "FAIL: callbacks of other mods failed"; return 1; }
	grep -aq '^SUMMARY .* failed=0$' "$u/out.txt" && return 0
	grep -aq '^SUMMARY' "$u/out.txt" || { echo "NO SUMMARY: server crashed or timed out"; grep -aA25 -m1 'ERROR' "$u/out.txt" || tail -30 "$u/out.txt"; }
	return 1
}
boot; result=$?
if [ -n "${WEB_DEFS:-}" ]; then
	src="$u/worlds/w"
	target="$WEB_DEFS"
	webdir="$(dirname "$target")/locales"
	backup=""
	locale_tags=()
	old_tags=()
	stale_tags=()
	if [ "$result" -ne 0 ]; then
		echo "FAIL: web definitions were not exported because generation failed"
		result=1
	else
		for f in "$src"/locale_*.js; do
			[ -f "$f" ] || continue
			tag=${f##*/locale_}; tag=${tag%.js}
			[ "$tag" = index ] && continue
			locale_tags+=("$tag")
		done
		if [ ! -s "$src/definitions.js" ] || [ ! -s "$src/locale_index.js" ] || [ ! -s "$src/locale_en.js" ] || [ ${#locale_tags[@]} -eq 0 ]; then
			echo "FAIL: web definitions export is incomplete"
			result=1
		fi
	fi
	if [ "$result" -eq 0 ]; then
		if ! mkdir -p "$(dirname "$target")" || ! mkdir -p "$webdir"; then
			echo "FAIL: cannot create the web export directories"
			result=1
		fi
	fi
	if [ "$result" -eq 0 ]; then
		backup=$(mktemp -d "${TMPDIR:-/tmp}/codebot-webexport.XXXXXX") || { echo "FAIL: cannot create an export backup"; result=1; }
		[ -n "$backup" ] && clean+=("$backup")
	fi
	if [ "$result" -eq 0 ]; then
		if [ -f "$webdir/index.js" ]; then
			while IFS= read -r old; do
				[ -n "$old" ] && old_tags+=("$old")
			done < <(grep -oE '"script"[[:space:]]*:[[:space:]]*"locales/[^"]*\.js"' "$webdir/index.js" 2>/dev/null | sed -E 's/.*"locales\/([^"]*)\.js".*/\1/')
		fi
		if [ ${#old_tags[@]} -gt 0 ]; then
			for old in "${old_tags[@]}"; do
				case "$old" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
				keep=0
				for tag in "${locale_tags[@]}"; do
					[ "$old" = "$tag" ] && keep=1
				done
				if [ "$keep" -eq 0 ] && [ -f "$webdir/$old.js" ]; then stale_tags+=("$old"); fi
			done
		fi
		backup_ok=1
		if [ -e "$target" ]; then cp "$target" "$backup/definitions.js" || backup_ok=0; fi
		if [ "$backup_ok" -eq 1 ] && [ -e "$webdir/index.js" ]; then cp "$webdir/index.js" "$backup/index.js" || backup_ok=0; fi
		if [ "$backup_ok" -eq 1 ]; then
			for tag in "${locale_tags[@]}"; do
				if [ -e "$webdir/${tag}.js" ]; then cp "$webdir/${tag}.js" "$backup/locale_${tag}.js" || { backup_ok=0; break; }; fi
			done
		fi
		if [ "$backup_ok" -eq 1 ] && [ ${#stale_tags[@]} -gt 0 ]; then
			for old in "${stale_tags[@]}"; do
				if [ -e "$webdir/${old}.js" ]; then cp "$webdir/${old}.js" "$backup/stale_${old}.js" || { backup_ok=0; break; }; fi
			done
		fi
		if [ "$backup_ok" -ne 1 ]; then
			echo "FAIL: cannot back up the previous web export"
			result=1
		fi
	fi
	if [ "$result" -eq 0 ]; then
		write_ok=1
		if ! cp "$src/definitions.js" "$target"; then echo "FAIL: cannot write $target"; write_ok=0; fi
		if [ "$write_ok" -eq 1 ] && ! cp "$src/locale_index.js" "$webdir/index.js"; then echo "FAIL: cannot write $webdir/index.js"; write_ok=0; fi
		if [ "$write_ok" -eq 1 ]; then
			for tag in "${locale_tags[@]}"; do
				if ! cp "$src/locale_${tag}.js" "$webdir/${tag}.js"; then
					echo "FAIL: cannot write $webdir/${tag}.js"
					write_ok=0
					break
				fi
			done
		fi
		if [ "$write_ok" -eq 1 ] && [ ${#stale_tags[@]} -gt 0 ]; then
			for old in "${stale_tags[@]}"; do
				if ! rm -f "$webdir/${old}.js"; then echo "FAIL: cannot remove stale $webdir/${old}.js"; write_ok=0; break; fi
			done
		fi
		if [ "$write_ok" -ne 1 ]; then
			echo "FAIL: web definitions export failed; restoring previous files"
			if [ -f "$backup/definitions.js" ]; then cp "$backup/definitions.js" "$target" || echo "FAIL: cannot restore $target"; else rm -f "$target"; fi
			if [ -f "$backup/index.js" ]; then cp "$backup/index.js" "$webdir/index.js" || echo "FAIL: cannot restore $webdir/index.js"; else rm -f "$webdir/index.js"; fi
			for tag in "${locale_tags[@]}"; do
				if [ -f "$backup/locale_${tag}.js" ]; then cp "$backup/locale_${tag}.js" "$webdir/${tag}.js" || echo "FAIL: cannot restore $webdir/${tag}.js"; else rm -f "$webdir/${tag}.js"; fi
			done
			for old in "${stale_tags[@]}"; do
				if [ -f "$backup/stale_${old}.js" ]; then cp "$backup/stale_${old}.js" "$webdir/${old}.js" || echo "FAIL: cannot restore $webdir/${old}.js"; fi
			done
			result=1
		fi
	fi
fi
# The second start on the same world checks what a real restart keeps, and that the mod works without the permission for sockets.
if [ -z "${1:-}" ] || [[ "restart: prepare" == *"${1:-}"* ]]; then
	printf 'codebot_test_boot = 2\nsecure.trusted_mods =\n' >> "$u/c.conf"
	boot || result=1
fi
# The third one has a curious mod in it, which must not get at the rights of codebot. It also shares the server in the network, for some seconds.
if [ -z "${1:-}" ] || [[ "probe:" == *"${1:-}"* ]]; then
	ln -s "$root/tests/codebot_probe" "$u/mods/aaa_codebot_probe"; echo "load_mod_aaa_codebot_probe = true" >> "$u/worlds/w/world.mt"
	printf 'codebot_test_boot = 3\nsecure.trusted_mods = codebot\ncodebot_local_share = network\n' >> "$u/c.conf"
	boot || result=1
fi
# Isolated worlds where the test mod presents headless single-player before Codebot.
worker_boot() {
	local single=$1 share=$2 filter=$3 w
	w=$(mktemp -d "${TMPDIR:-/tmp}/codebot-worker.XXXXXX"); clean+=("$w")
	mkdir -p "$w"/{games,mods,worlds/w}
	stage_game "$w" || return 1
	stage_mods "$w" || return 1
	cat > "$w/worlds/w/world.mt" <<W
gameid = mineclonia
backend = dummy
player_backend = dummy
auth_backend = sqlite3
mod_storage_backend = sqlite3
load_mod_aaa_codebot_singleplayer = true
load_mod_codebot = true
load_mod_codebot_tests = true
W
	cat > "$w/c.conf" <<W
mg_name = singlenode
mcl_singlenode_mapgen = false
server_announce = false
bind_address = 127.0.0.1
prometheus_listener_address = 127.0.0.1:$(( ${PORT:-31999} + 1000 ))
secure.trusted_mods = codebot
secure.http_mods = codebot_tests
codebot_local_port = $(( ${PORT:-31999} + 2000 ))
codebot_test_filter = ${filter}
codebot_test_browser = false
codebot_local_share = $share
codebot_test_singleplayer = $single
codebot_test_worker_mode = $worker_mode
codebot_test_synthetic_locale = ${SYNTHETIC_LOCALE:-false}
codebot_test_web_export = ${WEB_DEFS:+true}
W
	run_luanti "$w" --world "$w/worlds/w" --gameid mineclonia --config "$w/c.conf" \
		--port "${PORT:-31999}" --logfile "$w/log.txt" > "$w/out.txt" 2>&1
	local code=$?
	normalize_output "$w" || return 1
	if [[ $code = 124 || $code = 137 ]]; then echo "FAIL: worker stopped after ${TIMEOUT:-600} s"; return 1; fi
	if [ $code = 153 ]; then echo "FAIL: worker log grew over 200 MB"; return 1; fi
	if [ $code -ne 0 ]; then echo "FAIL: worker server exited with code $code"; tail -30 "$w/out.txt"; return 1; fi
	grep -aE '^(FAIL|SUMMARY|NOTE )' "$w/out.txt"
	if grep -aq '^SUMMARY passed=0 failed=0$' "$w/out.txt"; then echo "FAIL: worker boot ran zero tests"; return 1; fi
	grep -aE '(ERROR|WARNING)\[' "$w/out.txt" | grep -a 'mods/codebot/' && { echo "FAIL: codebot errors or warnings in worker log"; return 1; }
	grep -aqE '^SUMMARY passed=[1-9][0-9]* failed=0$' "$w/out.txt" && return 0
	grep -aq '^SUMMARY' "$w/out.txt" || { echo "NO SUMMARY: worker crashed or timed out"; grep -aA25 -m1 'ERROR' "$w/out.txt" || tail -30 "$w/out.txt"; }
	return 1
}
case "${1:-}" in
	""|worker|worker:*)
		codebot_filter=${1:-worker:}
		case "$codebot_filter" in
			"worker: sharing"*) ;;
			*) worker_boot true off "$codebot_filter" || result=1 ;;
		esac
		if [ -z "${1:-}" ] || [ "$1" = "worker" ] || [ "$1" = "worker:" ] \
				|| [[ "worker: sharing mode falls back to the ordinary server" == *"$1"* ]]; then
			worker_boot true network "$codebot_filter" || result=1
		fi ;;
esac
exit $result

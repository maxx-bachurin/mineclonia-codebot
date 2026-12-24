#!/usr/bin/env bash
# Checks a checkout or extracted release root: only Lua/static assets ship, with no launcher residue.
set -u
[ $# -ge 1 ] || { echo "usage: tests/check_runtime.sh <mod-root>"; exit 1; }
if ! root=$(cd "$1" && pwd); then echo "FAIL runtime: cannot enter $1"; exit 1; fi
bad=0
fail() { echo "FAIL runtime: $*"; bad=1; }
tmp=$(mktemp "${TMPDIR:-/tmp}/check_runtime.XXXXXX") || { echo "FAIL runtime: cannot create a temporary file"; exit 1; }
trap 'rm -f "$tmp"' EXIT
[ -f "$root/init.lua" ] || fail "init.lua is missing"
files=()
lua_files=()
if [ -e "$root/.git" ]; then
	gitr() { git -c safe.directory="$root" -C "$root" "$@"; }
	if ! gitr ls-files -z --cached --others --exclude-standard > "$tmp"; then
		fail "git ls-files failed"
	else
		while IFS= read -r -d '' rel; do
			path=$root/$rel
			[ -e "$path" ] || [ -L "$path" ] || continue
			top=${rel%%/*}
			if [ "$top" != "$rel" ]; then
				if ! attr=$(gitr check-attr export-ignore -- "$top"); then fail "git check-attr failed for $top"; continue; fi
				case "$attr" in *": export-ignore: set") continue ;; esac
			fi
			if ! attr=$(gitr check-attr export-ignore -- "$rel"); then fail "git check-attr failed for $rel"; continue; fi
			case "$attr" in *": export-ignore: set") continue ;; esac
			files+=("$path")
		done < "$tmp"
	fi
else
	if ! find "$root" \( -type f -o -type l \) -print0 > "$tmp"; then
		fail "find failed"
	else
		while IFS= read -r -d '' f; do files+=("$f"); done < "$tmp"
	fi
fi
for f in "${files[@]}"; do
	rel=${f#"$root"/}; base=${rel##*/}; ext=${base##*.}
	[ "$ext" = "$base" ] && ext="" || ext=$(printf '%s' "$ext" | tr 'A-Z' 'a-z')
	if [ -L "$f" ]; then fail "$rel is a symbolic link"; continue; fi
	[ -x "$f" ] && fail "$rel is executable"
	case "$rel" in
		web/*) case "$base" in LICENSE|ORIGIN) ;; *) case "$ext" in
			html|css|js|json|svg|png|gif|jpg|jpeg|webp|ico|cur|mp3|wav|ogg|woff|woff2|ttf|eot|md|txt) ;;
			*) fail "$rel is not an allowed static web asset" ;;
		esac ;; esac ;;
		*) case "$ext" in
			lua|md|txt|conf|json|tr|png|jpg|jpeg|gif|svg|ogg|wav|mp3) ;;
			*) case "$base" in LICENSE|README|CHANGELOG) ;; *) fail "$rel is not Lua or a static asset" ;; esac ;;
		esac ;;
	esac
	[ "$ext" = lua ] && lua_files+=("$f")
	case "$ext" in
		sh|bash|zsh|fish|ksh|csh|py|pyc|pyo|pyd|pyw|pyz|rb|pl|pm|php|jar|class|exe|dll|so|dylib|node|wasm|bin|out|app|msi|bat|cmd|ps1|com|apk|deb|rpm|whl|egg|toml|lock|luac)
			fail "$rel is executable code or a runtime package" ;;
		js|mjs|cjs) case "$rel" in web/*) ;; *) fail "$rel is script code outside web assets" ;; esac ;;
	esac
	case "$rel" in
		src/companion.lua|src/helper_core.lua|src/pause_core.lua|src/pause_driver.lua|src/pause_game.lua|src/pause_snapshot.lua)
			fail "$rel is a leftover pause-runtime module" ;;
	esac
	if ! first=$(od -An -tx1 -N2 "$f"); then fail "cannot read $rel"; continue; fi
	first=$(printf '%s' "$first" | tr -d '[:space:]')
	[ "$first" = "2321" ] && fail "$rel starts with a script shebang"
	if ! magic=$(od -An -tx1 -N4 "$f"); then fail "cannot read $rel"; continue; fi
	magic=$(printf '%s' "$magic" | tr -d '[:space:]')
	case "$magic" in
		7f454c46*|feedface*|feedfacf*|cefaedfe*|cffaedfe*|0061736d*|cafebabe*|4d5a*) fail "$rel is a native/runtime binary" ;;
		1b4c7561*|1b4c4a*) fail "$rel is precompiled Lua bytecode" ;;
	esac
done
bad_lua="os[[:space:]]*[.][[:space:]]*(execute|system|spawn|exec|fork)|os[[:space:]]*\[[[:space:]]*[\"'](execute|system|spawn|exec|fork)[\"']|io[[:space:]]*[.][[:space:]]*popen|io[[:space:]]*\[[[:space:]]*[\"']popen[\"']|posix[[:space:]]*[.][[:space:]]*(exec|spawn|fork|popen|system)|posix[[:space:]]*\[[[:space:]]*[\"'](exec|spawn|fork|popen|system)[\"']|package[[:space:]]*[.][[:space:]]*loadlib|loadlib[[:space:]]*[(]|ffi[[:space:]]*[.][[:space:]]*load|require[[:space:]]*([(]|[\"'])|(system|fork|exec[lv][[:alnum:]_]*|posix_spawn[[:alnum:]_]*|popen)[[:space:]]*[(]|__asm__[[:space:]]*[(][[:space:]]*\\\\?[\"'](system|fork|exec[lv][[:alnum:]_]*|posix_spawn[[:alnum:]_]*|popen)\\\\?[\"']"
lua_bad_count=0
for f in "${lua_files[@]}"; do
	rel=${f#"$root"/}
	hits=$(grep -EnE "$bad_lua" "$f" 2>&1); rc=$?
	if [ $rc -gt 1 ]; then fail "grep failed for $rel: $hits"; continue; fi
	[ $rc -eq 0 ] || continue
	while IFS= read -r hit; do
		content=${hit#*:}
		clean=$(printf '%s' "$content" | sed -E \
			-e "s/ffi[[:space:]]*[.][[:space:]]*load[[:space:]]*[(]?[[:space:]]*[\"']ws2_32[\"'][[:space:]]*[)]?//g" \
			-e "s/require[[:space:]]*[(]?[[:space:]]*[\"']ffi[\"'][[:space:]]*[)]?//g"); src=$?
		if [ $src -ne 0 ]; then fail "sed failed for $rel: $clean"; continue; fi
		remain=$(printf '%s\n' "$clean" | grep -EnE "$bad_lua" 2>&1); grc=$?
		if [ $grc -gt 1 ]; then fail "grep failed for $rel: $remain"; continue; fi
		if [ $grc -eq 0 ]; then
			[ $lua_bad_count -lt 20 ] && printf '%s:%s\n' "$rel" "$hit"
			lua_bad_count=$((lua_bad_count + 1))
		fi
	done <<< "$hits"
done
[ $lua_bad_count -gt 0 ] && fail "process launch, native module or FFI process declaration in shipped Lua"
if [ ${#files[@]} -gt 0 ]; then
	matches=$(grep -IniE 'pause\.py|uv run|uvx|\blupa\b|CODEBOT_PAUSE_FD|\bpause_fd\b|pause-aware launcher|pause_game|pause_driver|pause_core|pause_snapshot|src/companion\.lua|src/helper_core\.lua|helper_core\.lua|companion\.lua|subprocess\.Popen|socketpair\(' "${files[@]}" 2>&1); rc=$?
	if [ $rc -gt 1 ]; then fail "grep failed for shipped files: $matches"
	elif [ $rc -eq 0 ]; then printf '%s\n' "$matches" | sed "s#^$root/##" | head -20; fail "launcher or startup residue in shipped files"; fi
fi
[ $bad = 0 ] && echo "runtime: ok ($root)"
exit $bad

#!/usr/bin/env bash
# Usage: tests/prepare_release.sh <full Git ref> <directory containing codebot.zip>
# Print only the eligible tag on stdout. Other refs skip publication.
set -euo pipefail
number='(0|[1-9][0-9]*)'
stable="^refs/tags/v$number[.]$number[.]$number$"
[[ $1 =~ $stable ]] || exit 0
tag=${1#refs/tags/}
cd "$2"

unzip -p codebot.zip codebot/CHANGELOG.md | awk -v version="${tag#v}" '
    { sub(/\r$/, "") }
    /^##[[:space:]]+/ {
        sub(/[[:space:]]+$/, "")
        sub(/ - [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/, "")
        selected = ($0 == "## " version)
        if (selected) matches++
        next
    }
    selected && /^[[:space:]]*$/ { if (body) blanks++; next }
    selected {
        while (blanks > 0) { print ""; blanks-- }
        print
        body = 1
    }
    END {
        if (matches != 1 || !body) {
            print "Expected one nonempty section: ## " version " in CHANGELOG.md" > "/dev/stderr"
            exit 1
        }
    }
' > notes.md
sha256sum codebot.zip > codebot.zip.sha256
echo "$tag"

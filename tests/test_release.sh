#!/usr/bin/env bash
# Exercise release preparation offline, including the changelog inside the ZIP.
set -euo pipefail
prepare="$(cd "$(dirname "$0")" && pwd)/prepare_release.sh"
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT
cd "$tmp"
git init -q
archive() {
    cat > CHANGELOG.md
    git add CHANGELOG.md
    git archive --format=zip --prefix=codebot/ -o codebot.zip "$(git write-tree)"
    echo 'The working copy is not the release.' > CHANGELOG.md
}
fail() { echo "FAIL release preparation: $*" >&2; exit 1; }

for ref in refs/heads/v1.2.3 refs/pull/3/merge refs/tags/milestone refs/tags/v1.2 \
    refs/tags/v1.2.30-rc1 refs/tags/v01.2.3 refs/tags/v1.02.3 refs/tags/v1.2.03; do
    tag=$("$prepare" "$ref" .)
    [[ -z "$tag" && ! -e notes.md ]] || fail "accepted $ref"
done
archive <<'MD'
## Unreleased
future
## 1.2.30
other version
## 1.2.3 - 2026-12-24

- First line

### Details
- Last line

## 1.2.2
old
MD
tag=$("$prepare" refs/tags/v1.2.3 .)
[[ "$tag" == v1.2.3 ]] || fail "wrong tag"
printf '%s\n' '- First line' '' '### Details' '- Last line' | diff -u - notes.md
sha256sum --check codebot.zip.sha256
echo changed >> codebot.zip
if sha256sum --check codebot.zip.sha256 2>/dev/null >/dev/null; then fail "accepted modified ZIP"; fi

archive <<'MD'
## 0.10.0
Last section
MD
[[ "$("$prepare" refs/tags/v0.10.0 .)" == v0.10.0 ]] || fail "plain heading"
[[ "$(cat notes.md)" == 'Last section' ]] || fail "lost final section"
for fixture in '## Unreleased\nDraft' '## 1.2.30\nLater' '## 1.2.3\n \n## 1.2.2\nOlder' \
    '## 1.2.3\nOne\n## 1.2.3 - 2026-01-02\nTwo'; do
    printf '%b\n' "$fixture" | archive
    if "$prepare" refs/tags/v1.2.3 . >tag 2>err; then fail "accepted $fixture"; fi
    [[ ! -s tag && -s err ]] || fail "missing diagnostic or emitted a tag"
done
echo "release preparation: ok"

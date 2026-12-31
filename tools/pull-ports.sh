#!/bin/bash
# tools/pull-ports.sh: brings the tracked clones up to date, only straight ahead and only where nothing of ours is in them. Not juniorWee's: our own work lives there (fetched only).
one() {
    cd "$src/$1" || exit 1
    perl -e 'alarm 40; exec @ARGV' git fetch -q origin 2>/dev/null || { echo "$1: fetch FAILED"; return; }
    b=$(git symbolic-ref --short HEAD 2>/dev/null); u=$(git rev-parse --abbrev-ref '@{u}' 2>/dev/null); behind=$(git rev-list --count "HEAD..${u:-origin/HEAD}" 2>/dev/null)
    if [ "$1" = juniorWee__y700-gen5-macos ]; then echo "$1: fetched only; $(git rev-list --count HEAD..origin/HEAD 2>/dev/null) of the author's commits are not in ours"; return; fi
    if [ -n "$(git status --porcelain --untracked-files=no | head -1)" ]; then echo "$1 ($b): $behind behind, has changes of ours: left alone"; return; fi
    git merge -q --ff-only "${u:-origin/HEAD}" >/dev/null 2>&1 && echo "$1 ($b): was $behind behind, now at $(git log -1 --format='%h %ad' --date=format:'%d %b %H:%M')" || echo "$1 ($b): $behind behind, not straight ahead: left alone"
}
cd "$(dirname "$0")/../src" || exit 1; src=$PWD
for d in */; do [ -e "$d/.git" ] && one "${d%/}" & done; wait

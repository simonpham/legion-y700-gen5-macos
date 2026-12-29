#!/bin/bash
# tools/samplertest/samplertest.sh: builds samplertest, runs it here (an Apple chip, the reference) and on the tablet, and says how far apart the numbers are.
cd "$(dirname "$0")" || exit 1; out=$(mktemp -d "${TMPDIR:-/tmp}/samplertest.XXXXXX"); trap 'rm -rf "$out"' EXIT
flags=(-std=c++20 -fobjc-arc -O1 -mmacosx-version-min=26.0 -framework Foundation -framework Metal samplertest.mm)
xcrun clang++ -arch arm64 "${flags[@]}" -o "$out/here" && xcrun clang++ -arch arm64e "${flags[@]}" -o "$out/there" || exit 1
"$out/here" > "$out/a" 2>/dev/null || exit 1; base64 < "$out/there" | ../live/tablet.sh 'base64 -d > ~/.y700/samplertest; chmod +x ~/.y700/samplertest'
perl -e 'alarm 90; exec @ARGV' ../live/tablet.sh '~/.y700/samplertest 2>/dev/null' > "$out/b"
python3 -I - "$out/a" "$out/b" <<'PY'
import sys, re
a, b = ([l.rstrip('\n') for l in open(p)] for p in sys.argv[1:3])
if len(a) != len(b): sys.exit(f'{len(a)} lines here, {len(b)} on the tablet')
worst = 0; bad = 0
for x, y in zip(a, b):
    n, m = (re.findall(r'-?\d+\.\d{3}', t) for t in (x, y))
    far = max([abs(float(p) - float(q)) for p, q in zip(n, m)] or [0]); worst = max(worst, far)
    if len(n) != len(m) or far > .008 or (not n and x != y): bad += 1; print('here  ', x); print('tablet', y)      # 2 of 255: how finely a filter weighs
print(f'{len(a)} lines, {bad} differ, the farthest numbers {worst:.3f} apart'); sys.exit(bad != 0)
PY

#!/bin/bash
# tools/live/passbench.sh [FRAMES] [NAMEPART]: tools/passbench on the tablet three ways: the driver's rules, all in main memory, tiles wherever a pass can have
# them. One line a scene: milliseconds each way, and which way won. "PICTURES DIFFER" when the three don't give the same picture. About a minute.
set -u
cd "$(dirname "$0")/../.." || exit 1
here=local/passbench; mkdir -p $here; from=tools/passbench/passbench.mm
[ $here/passbench -nt $from ] || { xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o $here/passbench $from && codesign -s - -f $here/passbench 2> /dev/null; } || exit 1
on() { perl -e 'alarm shift; exec @ARGV' "$1" tools/live/tablet.sh "$2"; }
sum=$(shasum -a 256 < $here/passbench | cut -c1-64)
[ "$(on 20 'shasum -a 256 < ~/.y700/passbench 2>/dev/null' | cut -c1-64)" = "$sum" ] || base64 < $here/passbench | on 40 'base64 -d > ~/.y700/passbench && chmod +x ~/.y700/passbench' || exit 1
way() { on 90 "cd ~/.y700; ${1:+$1 }${EXTRA:+$EXTRA }./passbench ${2:-15} '${3:-}' 2>&1" | grep ' ms \|FAILED\|no pipeline\|no shaders' > "$here/$4.txt"; }
way "" "${1:-15}" "${2:-}" rules; way "NATIVE_METAL_FORCE_SYSMEM=1" "${1:-15}" "${2:-}" memory; way "NATIVE_METAL_A840_SYSMEM_FIRST=0" "${1:-15}" "${2:-}" tiles
python3 -I - $here <<'PY'
import sys,re
def read(n):
    r={}
    for l in open(f'{sys.argv[1]}/{n}.txt'):
        m=re.match(r'(.{34}) +([\d.]+) ms .*picture (\w+)',l)
        if m: r[m[1].strip()]=(float(m[2]),m[3])
        else: print(n+':',l.rstrip()[:160])
    return r
a,b,c=read('rules'),read('memory'),read('tiles')
print(f"{'milliseconds of the graphics chip':36}{'rules':>8}{'memory':>8}{'tiles':>8}")
for k in a:
    if k not in b or k not in c: continue
    best=min(b[k][0],c[k][0]); lost=a[k][0]/best-1
    print(f'{k:36}{a[k][0]:8.2f}{b[k][0]:8.2f}{c[k][0]:8.2f}  '+('the rules lose %.0f %%'%(lost*100) if lost>.07 else '')+('' if a[k][1]==b[k][1]==c[k][1] else '  PICTURES DIFFER'))
PY

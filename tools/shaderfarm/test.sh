#!/bin/bash
# tools/shaderfarm/test.sh [PROGRAM]: compiles two sets of shaders with our compiler (PROGRAM: a finished shaderfarm, else it is built). Runs on this Mac, in about a
# minute. 1: shaders that never end (endless.metal), three crashed it once. 2: the shaders of tools/arraytest, which carry a texture from one part of a program to
# another: none of them may read the table of argument buffers (base2 in the chip's code), only the one that has such a buffer. 3: one small shader for each function
# of Metal (words.py); it may refuse only the features named here, which need more than a function.
set -eu
here=$(cd "$(dirname "$0")" && pwd); d=$(mktemp -d "${TMPDIR:-/tmp}/shaderfarm.XXXXXX"); trap 'rm -r "$d"' EXIT
farm=${1:-$d/shaderfarm}; [ $# -gt 0 ] || bash "$here/build.sh" "$farm" 2> /dev/null
xcrun clang -w -fobjc-arc -framework Foundation -framework Metal "$here/mklib.m" -o "$d/mklib"
"$d/mklib" "$here/endless.metal" "$d/endless.metallib" > /dev/null
"$farm" "$d/endless.metallib"
sed -n '/@R"(/,/^)";/p' "$here/../arraytest/arraytest.mm" | sed '1d;$d' > "$d/lists.metal"; "$d/mklib" "$d/lists.metal" "$d/lists.metallib" > /dev/null
FARM_SHOW=1 "$farm" "$d/lists.metallib" > "$d/lists.txt" 2>&1 || /usr/bin/grep '^FAILED' "$d/lists.txt" || true
wrong=$(awk '/^== [a-zA-Z]+$/{f=$2} /base2/ && f != "argumentBuffer"{print f}' "$d/lists.txt" | sort -u)
echo "== $(/usr/bin/grep -c '^== [a-zA-Z]*$' "$d/lists.txt") shaders that carry a texture, wrong table: $(echo ${wrong:-none})"
[ -z "$wrong" ] && ! /usr/bin/grep -q '^FAILED' "$d/lists.txt" || exit 1
known="f_bary image_atomic_ulong m_mesh m_object raster_rate ray_query t_tile v_tessellation"
mkdir "$d/words"; python3 -I "$here/words.py" > "$d/words.txt"; "$d/mklib" "$d/words.txt" "$d/words/" > /dev/null
find "$d/words" -name '*.metallib' -print0 | xargs -0 -P 4 -n 60 "$farm" > "$d/out" 2>&1 || true
seen=$(awk '/^== /{n+=$2} END{print n+0}' "$d/out"); all=$(ls "$d/words" | wc -l | tr -d ' ')
sed -n 's/^FAILED \([a-z0-9_]*\)\.metallib.*/\1/p' "$d/out" | sort > "$d/refused"; tr ' ' '\n' <<< "$known" | sort > "$d/known"
echo "== $seen of $all small shaders looked at, $(wc -l < "$d/refused" | tr -d ' ') refused, $(wc -l < "$d/known" | tr -d ' ') of them known"
[ "$seen" = "$all" ] || { echo "the compiler died on one"; exit 1; }
new=$(comm -23 "$d/refused" "$d/known"); [ -z "$new" ] || { echo "refused:" $new; exit 1; }
echo "shaderfarm test: all good"

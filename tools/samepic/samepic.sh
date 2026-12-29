#!/bin/bash
# tools/samepic/samepic.sh tablet|here CLIP...   Are the hardware decoder's pictures the right ones? samepic.m prints a checksum of each, ffmpeg's own decoder
# on this Mac the checksum of the same picture. On the tablet the clips are ~/.y700/dec/NAME (copied there if missing). Says for each clip how many differ, and the first.
cd "$(dirname "$0")/../.." || exit 1
where=$1; shift; T=tools/live/tablet.sh; w=$(mktemp -d "${TMPDIR:-/tmp}/samepic.XXXXXX"); trap 'rm -rf "$w"' EXIT; wrong=0
xcrun clang -target arm64-apple-macos26.0 -O2 -Wall -Wextra -Werror -fobjc-arc tools/samepic/samepic.m -framework AVFoundation -framework CoreMedia -framework CoreVideo \
    -framework VideoToolbox -framework Foundation -o "$w/samepic" && codesign -s - -f "$w/samepic" 2>/dev/null || exit 1
[ "$where" = here ] || $T 'cat > ~/.y700/dec/samepic && chmod +x ~/.y700/dec/samepic' < "$w/samepic" || exit 1
for c in "$@"; do
    n=$(basename "$c"); f=nv12; case $(ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt -of csv=p=0 "$c") in *10le*) f=p010le;; esac
    ffmpeg -v error -i "$c" -map 0:v:0 -fps_mode passthrough -pix_fmt $f -f framehash -hash sha256 - </dev/null | awk -F', *' '!/^#/{print $NF}' > "$w/right"
    if [ "$where" = here ]; then "$w/samepic" "$c" > "$w/got" 2> "$w/said"
    else
        $T "[ \"\$(stat -f %z ~/.y700/dec/$n 2>/dev/null)\" = $(stat -f %z "$c") ]" || $T "cat > ~/.y700/dec/$n" < "$c"
        $T "~/.y700/dec/samepic ~/.y700/dec/$n" < /dev/null > "$w/got" 2> "$w/said"
    fi
    r=$(wc -l < "$w/right") g=$(wc -l < "$w/got")
    d=$(paste -d' ' "$w/right" "$w/got" | awk '$1!=$2{++n; if (!f) f=NR} END{print n+0, f+0}')
    echo "$n: $((r)) pictures, $((g)) from the hardware, ${d% *} differ$([ "${d#* }" = 0 ] || echo ", the first is number ${d#* }") ($(tail -1 "$w/said"))"
    [ "${d% *}" = 0 ] && [ "$r" -gt 0 ] || wrong=1
done
exit $wrong

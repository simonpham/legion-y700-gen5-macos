#!/bin/bash
# tools/live/encoder.sh [mac] [FIRST [LAST]]: the video encoder's test, one case after the other, from the most harmless to the hardest. Stops at the first
# case that goes wrong. Needs macOS with baldur-video-enc=1 on the tablet; "mac" runs the same cases on this Mac, to test the test. About 4 minutes.
# Each case makes a new film with one kind of encoder and no other, then macOS's software decoder reads both films and compares every picture.
# A line a case: pictures a second, watts before and during, how like its source the worst picture is (dB), ok or what went wrong.
set -u
cd "$(dirname "$0")/../.." || exit 1
mac=no; [ "${1:-}" = mac ] && { mac=yes; shift; }
first=${1:-1} last=${2:-99}
film=port/src/UniXNU-baldur/package/BaldurVideo/userland/baldur-film-test.m
here=local/encoder; mkdir -p $here
frameworks="-framework AVFoundation -framework AppKit -framework CoreMedia -framework CoreVideo -framework Foundation -framework IOKit -framework Metal -framework QuartzCore -framework VideoToolbox"
[ $here/film -nt $film ] || xcrun clang -fobjc-arc -O1 -w -arch arm64e -arch arm64 -mmacosx-version-min=26.0 -o $here/film $film $frameworks || exit 1
clip() { # NAME SIZE SECONDS FORMAT CODEC...: moving shapes, a running clock and noise, so that the encoder has work
    [ -s "$here/$1" ] || ffmpeg -v error -y -f lavfi -i "testsrc2=size=$2:rate=30:duration=$3" -vf "noise=alls=6:allf=t,format=$4" "${@:5}" -b:v 30M -tag:v "$tag" "$here/$1" || exit 1
}
tag=avc1 clip hd.mov 1920x1080 10 yuv420p -c:v libx264 -preset veryfast
tag=hvc1 clip hd10.mov 1920x1080 5 yuv420p10le -c:v libx265 -preset ultrafast -x265-params log-level=none
tag=avc1 clip uhd.mov 3840x2160 5 yuv420p -c:v libx264 -preset veryfast
if [ $mac = yes ]; then there=$PWD/$here; on() { perl -e 'alarm shift; exec @ARGV' "$1" bash -c "$2"; }
else
    there='$HOME/.y700/encoder'; on() { perl -e 'alarm shift; exec @ARGV' "$1" tools/live/tablet.sh "$2"; }
    on 20 "mkdir -p $there" || { echo "the tablet does not answer"; exit 1; }
    for f in film hd.mov hd10.mov uhd.mov; do
        sum=$(shasum -a 256 < $here/$f | cut -c1-64)
        [ "$(on 20 "shasum -a 256 < $there/$f 2>/dev/null" | cut -c1-64)" = "$sum" ] && continue
        base64 < $here/$f | perl -e 'alarm 110; exec @ARGV' tools/live/tablet.sh "base64 -d > $there/$f && chmod +x $there/$f"
        [ "$(on 20 "shasum -a 256 < $there/$f" | cut -c1-64)" = "$sum" ] || { echo "$f did not arrive whole"; exit 1; }
    done
fi
n=0 made=
run() { # NAME LEAST_DB SOURCE KIND MBIT [h264] [full]
    n=$((n + 1)); [ $n -ge "$first" ] && [ $n -le "$last" ] || return 0
    local name=$1 least=$2 from=$3 kind=$4; shift 4
    if [ $mac = no ]; then
        t=$(on 15 'ioreg -rn AppleSmartBattery | awk "/\"Temperature\" /{print \$NF}"'); [ "${t:-9999}" -lt 4300 ] || { echo "$n $name: the battery has ${t:-?}/100 C or nobody answers: stopped"; exit 2; }
    fi
    out=$(on 110 "cd $there && ./film --meter ./film --encode $kind $from new-$n.mov $* 2>&1; ./film --compare $from new-$n.mov $least 2>&1; rm -f new-$n.mov")
    local speed watts like said=ok
    speed=$(echo "$out" | grep -o '[0-9]* pictures/s, [0-9.]* Mbit/s of [0-9.]* asked'); watts=$(echo "$out" | grep -o '[0-9.]* W before, [0-9.]* W during' | head -1)
    like=$(echo "$out" | grep -o '[0-9.]* at the worst' | cut -d' ' -f1); echo "$out" | grep -q '^compare: ok' || said="WRONG"; echo "$out" | grep -q '^FAILED\|does not take' && said="WRONG"
    [ $kind = hardware ] && { echo "$out" | grep -q 'hardware 1,' || said="WRONG: not the chip"; }
    printf '%2d %-34s %s; %s; %s dB at the worst; %s\n' $n "$name" "${speed:-no speed}" "${watts:-no watts}" "${like:-none}" "$said"
    [ "$said" = ok ] || { echo "$out" | sed 's/^/     /' | cut -c1-300; exit 1; }
}
run "H.264 1080p, software"        30 hd.mov   software 12 h264
run "H.264 1080p, the chip"        30 hd.mov   hardware 12 h264
run "HEVC 1080p, the chip"         30 hd.mov   hardware 12
run "H.264 1080p full range"       30 hd.mov   hardware 12 h264 full
run "HEVC 1080p full range"        30 hd.mov   hardware 12 full
run "HEVC 1080p 10 bit"            30 hd10.mov hardware 12
run "HEVC 10 bit full range"       30 hd10.mov hardware 12 full
run "H.264 1080p at 1 Mbit/s"      15 hd.mov   hardware 1 h264
run "HEVC 1080p at 1 Mbit/s"       15 hd.mov   hardware 1
run "H.264 4K, the chip"           30 uhd.mov  hardware 40 h264
run "HEVC 4K, the chip"            30 uhd.mov  hardware 40
ran=$(( (last < n ? last : n) - first + 1 )); [ $ran -gt 0 ] && echo "the encoder: $ran of $n cases tried, all right"

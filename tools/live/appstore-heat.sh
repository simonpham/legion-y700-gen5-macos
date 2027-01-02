#!/bin/bash
# appstore-heat.sh [SECONDS] [ROUNDS]: on the tablet (tools/live/tablet.sh 'bash -s' < this). Opens the App Store in three ways in turns and says for each: how many pictures
# mediaanalysisd read the text of and how large they were, its processor time, the battery's draw and the warmest sensor. No setting of the owner changes.
#   YES   as ever
#   NO    Live Text off, by an argument of that one start
#   SLOW  Live Text on, but the reader counts as background work (taskpolicy -b) and such work does not raise the clocks (debug.baldur_cpu_background, BACKLOG 242). Both are undone after the turn.
# Why: BACKLOG 173. Who in the App Store asks is not known: its own libraries do not link the reader, but AVKit does: each pause of an H.264 film in its view has one picture read (tried on the M1 Pro), and the preview films are AVKit's.
# Needs the lit, unlocked screen. Stops if the App Store is open already: that is the owner's.
sysctl -n debug.baldur_screen > /dev/null 2>&1 || { echo "this is not the tablet: tools/live/tablet.sh 'bash -s' < $0"; exit 1; }      # it opens programs
T=${1:-45}; N=${2:-1}; D=$(mktemp -d /tmp/appstore.XXXXXX) || exit 1
APP="/System/Applications/App Store.app"
store() { pgrep -f "^$APP/Contents/MacOS/App Store"; }
spent() { ps -axo time=,comm= | awk '/mediaanalysisd$/{n=split($1,t,":"); s=0; for(i=1;i<=n;i++) s=s*60+t[i]; all+=s} END{printf "%.2f", all}'; }   # the user's and the system's own
reader() { pgrep -u "$(id -u)" -x mediaanalysisd; }
slowly() { while :; do for p in $(reader); do taskpolicy -b -p "$p" 2>/dev/null; done; sleep 0.5; done; }   # macOS starts the reader when it is asked and ends it again
usual() { [ -n "$SLOWLY" ] && kill "$SLOWLY" 2>/dev/null && wait "$SLOWLY" 2>/dev/null; SLOWLY=; for p in $(reader); do taskpolicy -B -p "$p" 2>/dev/null; done; [ -n "$CLOCKS" ] && sysctl -w debug.baldur_cpu_background="$CLOCKS" >/dev/null; }
SLOWLY=; CLOCKS=$(sysctl -n debug.baldur_cpu_background 2>/dev/null); trap usual EXIT
[ -z "$(store)" ] || { echo "the App Store is open already: not touched"; exit 1; }
for ((r = 0; r < N; ++r)); do for turn in YES NO SLOW; do
    live=YES; [ $turn = NO ] && live=NO
    if [ $turn = SLOW ]; then
        [ -n "$CLOCKS" ] && sysctl -w debug.baldur_cpu_background=1 >/dev/null || echo "this kernel cannot hold the clocks for background work: only the priority changes"
        slowly & SLOWLY=$!
    fi
    /usr/bin/log stream --level info --style compact --predicate '(process == "App Store" AND subsystem == "com.apple.VisionKit") OR process == "mediaanalysisd" AND (eventMessage CONTAINS "RecognitionTask running" OR eventMessage CONTAINS "documentOutputRegion")' > "$D/log" 2>&1 & L=$!
    sleep 1; from=$(spent)
    open -a "$APP" --args -AppleLiveTextEnabled $live; draw=0; looks=0
    for ((s = 0; s < T; s += 5)); do sleep 5; mw=$(sysctl -n debug.baldur_draw 2>/dev/null | grep -oE '^-?[0-9]+'); [ "${mw:-0}" -gt 0 ] && draw=$((draw + mw)) && looks=$((looks + 1)); done
    to=$(spent); ps -M -p "$(pgrep -x mediaanalysisd | head -1)" -o pri 2>/dev/null | awk 'NR>1{print $NF}' | sort -n | uniq -c | tr '\n' ';' > "$D/pri"
    [ $turn = SLOW ] && usual
    kill $L; wait $L 2>/dev/null
    for p in $(store); do kill "$p"; done
    printf 'Live Text %-4s  %3d pictures read, %6.1f s of processor time in %d s, %s mW\n' $turn "$(grep -cF "RecognitionTask running..." "$D/log")" "$(echo "$to - $from" | bc)" "$T" "$([ $looks -gt 0 ] && echo $((draw / looks)) || echo "no number for")"
    echo "   sizes: $(grep -oE 'image=\{[^}]*\}' "$D/log" | sort | uniq -c | sort -rn | head -8 | tr -s ' \n' ' ')"
    echo "   priorities: $(cat "$D/pri")"
    echo "   the App Store's side:"; grep "App Store\[" "$D/log" | grep -v "^Filtering" | sed -E 's/^.*\[com.apple.VisionKit:[^]]*\] //; s/0x[0-9a-f]+/0x/g; s/[0-9A-F]{8}-[0-9A-F-]{27}/UUID/g; s/[0-9]+\.[0-9]+/N/g' | sort | uniq -c | sort -rn | head -6 | cut -c1-200
    sleep 8
done; done
rm -r "$D"

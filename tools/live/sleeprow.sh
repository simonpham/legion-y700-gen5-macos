#!/bin/bash
# [SET='NAME=VALUE ...'] [TRY='WORD ...'] tools/live/sleeprow.sh NAME TIMES SECONDS
#     TIMES sleeps in a row that the tablet begins by itself (dailysleep.sh, level 3), each SECONDS long, while this Mac measures at its port what the tablet takes
#     (tools/cablewatts, PORT=3). SET: switches of debug.baldur_ for this row, e.g. SET='sleep_storage=4', put back at the end. TRY: requests that the last
#     core takes back for each sleep (debug.baldur_sleep_try, test images: 'L5B_E0+4=0:1' = that supply off asleep, on awake), none at the end.
#     Comparing = two rows with other names, then tools/cablewatts/cablewatts.sh asleep logs/sleeprows/*.curve
#     Kept as logs/sleeprows/NAME.txt (settings, the chip's own counters before and after, the kernel's lines) and NAME.curve. With a test image it says how often and how
#     long the whole chip (aosd), the main supply (cxsd) and the memory (ddr) were off. A REAL DEEP SLEEP: only with somebody awake beside the tablet, told before.
cd "$(dirname "$0")/../.." || exit 1
[ $# = 3 ] || { sed -n 2,9p "$0"; exit 2; }
name=$1 times=$2 most=$3 kept=logs/sleeprows; out=$kept/$name.txt
mkdir -p $kept; [ ! -e "$out" ] || { echo "$out is there already: take another name"; exit 2; }
over() { perl -e 'alarm 15; exec @ARGV' tools/live/tablet.sh "$@"; }
count() { tools/live/lab.sh 'read c3f0048 28' | python3 -I tools/live/chipcount.py; }
settings() { over 'for n in sleep_lists sleep_votes sleep_storage sleep_watchdog sleep_level sleep_try sleep_most wifi_sleep panelsleep audio_rest; do echo "$n=$(sysctl -n debug.baldur_$n)"; done' | tr '\n' ' '; echo; }
before=""
for pair in $SET; do
    was=$(over "sysctl -n debug.baldur_${pair%%=*}") && [ -n "$was" ] || { echo "no switch debug.baldur_${pair%%=*}"; exit 1; }
    before="$before ${pair%%=*}=$was"; over "sysctl -w debug.baldur_$pair" >/dev/null || { echo "$pair refused"; exit 1; }
done
[ -z "${TRY:-}" ] || over "sysctl -w 'debug.baldur_sleep_try=$TRY'" >/dev/null || { echo "the words were refused: $TRY"; exit 1; }
{ echo "settings: $(settings)"; echo "before:"; count; } >> "$out" 2>&1
long=$(( times * (most + 25) + 240 ))
tools/cablewatts/cablewatts.sh watch $long $kept/$name.curve & meter=$!
echo "$(date +%T) the row begins: $times sleeps of $most s"
LEVEL=3 MOST=$most TIMES=$times tools/live/dailysleep.sh start $(( long - 120 )) >> "$out" 2>&1 ||
    { echo "THE ROW DID NOT BEGIN: $(tail -1 "$out")"; kill $meter 2>/dev/null; rm -f "$kept/$name.curve"; mv "$out" "$kept/$name.failed"; exit 1; }
begin=$(date +%s) how="NOT OVER after $long s"
sleep $(( times * most / 2 + 20 ))
while [ $(( $(date +%s) - begin )) -lt $long ]; do
    case "$(tools/live/dailysleep.sh result 2>/dev/null | tail -1)" in *over*) how=over; break;; esac
    sleep 6
done
echo "$(date +%T) $how"; kill $meter 2>/dev/null
{ echo "$how"; tools/live/dailysleep.sh result; echo "after:"; count; } >> "$out" 2>&1
for pair in $before; do over "sysctl -w debug.baldur_$pair" >/dev/null || echo "$pair NOT put back"; done
[ -z "${TRY:-}" ] || over "sysctl -w debug.baldur_sleep_try=" >/dev/null || echo "the words are STILL THERE"
for n in 1 2 3 4 5 6 7 8; do [ -e /dev/cu.usbmodemBALDURDBG1 ] && break; sleep 1; done
perl -e 'alarm 9; exec @ARGV' cat /dev/cu.usbmodemBALDURDBG1 2>/dev/null | LC_ALL=C tr -d '\000' | LC_ALL=C /usr/bin/grep -a -o "BALDUR [A-Z][a-z]*: [^\[]*" >> "$out"
cut -c1-330 "$out" | LC_ALL=C /usr/bin/grep -v "^BALDUR" 
LC_ALL=C /usr/bin/grep "the lists: stage\|sleep [0-9]* over\|BALDUR Panel\|wake line\|slept so far\|closed, but\|STILL ON\|LOST\|its chip\|storage's chip" "$out" | tail -40 | cut -c1-250
tools/cablewatts/cablewatts.sh curve $kept/$name.curve | tail -60
tools/cablewatts/cablewatts.sh asleep $kept/$name.curve

#!/bin/bash
# tools/live/order.sh [ORDERS]: what the order of the jobs is worth (debug.baldur_gpu_order; default "0 1"). For each: how long a small job of another program waits
# behind a busy one and what the busy one gets done (tools/ahead), and a page scrolled in the test Chrome next to the same load. Needs local/ahead/ahead. About two minutes
# for both: run it with one of them at a time when the caller may not take so long.
cd "$(dirname "$0")/../.."; T=tools/live/tablet.sh
base64 < local/ahead/ahead | $T 'base64 -d > ~/.y700/ahead; chmod +x ~/.y700/ahead'
was=$($T 'sysctl -n debug.baldur_gpu_order')
for order in ${1:-0 1}; do
  echo "== order $order"
  $T "sysctl -w debug.baldur_gpu_order=$order >/dev/null; sysctl -n debug.baldur_gpu_waits >/dev/null
      { ~/.y700/ahead 4 2 0 1 3 8 32; ~/.y700/ahead 0.2 2 32; ~/.y700/ahead 12 2 3; } 2>&1 | grep -v '^\[NM-V2'; sysctl -n debug.baldur_gpu_waits" | cut -c1-250
  tools/live/chrome.sh start | tail -1 | cut -c1-120
  tools/live/scroll.sh 6 'sysctl -n debug.baldur_gpu_waits' 'sysctl -n debug.baldur_gpu_waits; (nohup ~/.y700/ahead 4 7 8 >/dev/null 2>&1 &)' 2>&1 | sed 's/^.*nohup.*&): /while 8 jobs of 4 ms wait: /; s/^sysctl[^:]*: //' | cut -c1-200
  $T 'sysctl -n debug.baldur_gpu_waits'
  tools/live/chrome.sh stop >/dev/null 2>&1
done
$T "sysctl -w debug.baldur_gpu_order=$was" >/dev/null

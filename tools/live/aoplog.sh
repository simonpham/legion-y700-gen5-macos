#!/bin/bash
# tools/live/aoplog.sh [FILE]   the log of the tablet's always-on processor (AOP): what it did while everything else slept. 59 entries, the oldest first: number, time in
# seconds, distance to the one before, eight letters, a value. Then its counters. Needs a test image (tools/live/lab.sh). FILE: an answer that was kept, instead of asking.
cd "$(dirname "$0")/../.." || exit 1
if [ $# -gt 0 ]; then cat "$1"; else tools/live/lab.sh 'read c370000 64' 'read c370100 64' 'read c370200 64' 'read c370300 64'; fi | python3 -I tools/live/aoplog.py

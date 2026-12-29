#!/bin/bash
# tools/live/refusedformats.sh [LAST]: which picture formats our Metal driver refused in the last day (or LAST, like 3h, 2d), and to which program. About half a minute.
cd "$(dirname "$0")/../.." && perl -e 'alarm 110; exec @ARGV' tools/live/tablet.sh "/usr/bin/log show --last ${1:-1d} --style compact --predicate 'subsystem == \"org.unixnu.nativemetal\"' 2>/dev/null | grep 'mtlFmt=' | sed -E 's/^.{24}//' | grep -o '^[^\\[]*\\[\\|mtlFmt=[0-9]*' | paste - - | sort | uniq -c | sort -rn | head -20; echo 'the log is read'"

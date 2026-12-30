#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# The logs of earlier runs: made up, put on the shelves the way the driver does, read back with the tool that runs on the Mac.
set -eu
here=$(cd "$(dirname "$0")" && pwd); lab=$here/../../../../..; w=$(mktemp -d "${TMPDIR:-/tmp}/log-shelf.XXXXXX"); trap 'rm -rf "$w"' EXIT
xcrun clang++ -std=c++20 -O1 -Wall -Wextra -fsanitize=address,undefined "$here/log_shelf.cpp" -o "$w/log_shelf"
xcrun clang++ -std=c++20 -O1 -Wall -Wextra "$here/report_times.cpp" -o "$w/report_times"; "$w/report_times"
xcrun clang++ -std=c++20 -O1 -Wall -Wextra "$here/return_timer.cpp" -o "$w/return_timer"; "$w/return_timer"
python3 -I "$here/earlier_logs.py" make "$w" "$lab/src/UniXNU-sheng/scripts"
"$w/log_shelf" "$w/region.bin" "$w"/copy-?.bin
mkdir -p "$w/logs/m3-log7/run4-4000"                             # of these one was fetched before
python3 -I "$lab/tools/pull-earlier-logs.py" "$w/logs/m3-log8" --file "$w/region.bin"
python3 -I "$here/earlier_logs.py" check "$w"

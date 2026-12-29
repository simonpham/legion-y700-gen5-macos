#!/bin/bash
# tools/live/load.sh monitor|tablet SECONDS [QUERY]: runs load.html, always the same work, in the tablet's test Chrome (chrome.sh start) and says how
# many pictures a second it reaches and what every program costs meanwhile. QUERY as in load.html, for instance only=flat or fps=60. WINDOW=left,top,width,height
# for another place: windows that lie on top of the page (the Y700 button) cost WindowServer passes of their own.
set -eu
here=$(cd "$(dirname "$0")" && pwd); s=${2:?seconds}
case ${1:-} in monitor) w=${WINDOW:--178,-1080,1900,1070};; tablet) w=${WINDOW:-0,30,1520,900};; *) echo "load.sh monitor|tablet SECONDS [QUERY]"; exit 2;; esac
"$here/tablet.sh" 'cat > /tmp/y700-load.html' < "$here/load.html"
trap '"$here/tablet.sh" "rm -f /tmp/y700-load.html"' EXIT
WINDOW=$w node "$here/load.mjs" "file:///tmp/y700-load.html?${3:-}" "$s" "$here/sample.sh" "$1${3:+ $3}"

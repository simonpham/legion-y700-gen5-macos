#!/bin/bash
# tools/live/trydriver.sh 'COMMANDS': run commands on the tablet, in ~/.y700, with the driver copy in ~/.y700/try instead of the image's (tools/trydriver).
# 'BOTH: COMMANDS' runs them with the image's driver first. The driver's own lines on stderr are left out.
cd "$(dirname "$0")/../.." || exit 1
c=$1 both=; case "$c" in BOTH:*) both=yes; c=${c#BOTH:};; esac
{ [ -z "$both" ] || printf 'echo "== the image'"'"'s driver"; ( %s )\n' "$c"
  # shellcheck disable=SC2016
  printf 'echo "== the driver to try"; export DYLD_INSERT_LIBRARIES=$HOME/.y700/trydriver.dylib TRYDRIVER=$HOME/.y700/try/NMAdrenoMetal.bundle; ( %s )\n' "$c"; } > "${TMPDIR:-/tmp}/trydriver.$$"
tools/live/tablet.sh "cd ~/.y700; $(cat "${TMPDIR:-/tmp}/trydriver.$$")" 2>&1 | /usr/bin/grep -v '^\[NM-V2\|^trydriver: /'; rm -f "${TMPDIR:-/tmp}/trydriver.$$"

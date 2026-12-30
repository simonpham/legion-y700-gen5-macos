#!/bin/bash
# tools/live/tryswitch.sh NAME=VALUE...: one or more switches of the Metal driver (environment variables) for test programs only: does every picture stay right, and what does it
# cost or bring? The desktop keeps running without them. About a minute; what is not right is printed.
cd "$(dirname "$0")/../.."
[ $# -gt 0 ] || { echo "tools/live/tryswitch.sh NAME=VALUE..."; exit 1; }
tools/live/tablet.sh "export $*; echo '== $*'; cd ~/.y700
  for t in 'msaatest' 'ordertest 3' 'tabletest 2' 'edgetest' 'picturetest 1' 'nulltexture' 'samplertest' 'planartest' 'arraytest'; do
    ./\${=t} > /tmp/try.txt 2>&1; c=\$?; echo \"\$(grep -v '^\[NM-V2' /tmp/try.txt | tail -1 | cut -c1-110) (\${t%% *}, exit \$c)\"
    [ \$c = 0 ] || grep -v '^\[NM-V2' /tmp/try.txt | grep -i 'wrong' | head -3 | cut -c1-200
  done; /private/var/ngpu/bin/baldur-gl-test 2>/dev/null | tail -1; ls -t ~/Library/Logs/DiagnosticReports 2>/dev/null | head -1"
[ $# = 1 ] && SWITCH=$1 tools/live/passbench.sh 2>&1 | tail -17 | cut -c1-110

#!/bin/bash
# tools/live/chrome.sh start|crashes|stop: a Chrome of its own on the tablet, with an empty profile, that webgl.mjs and play.mjs drive through
# 127.0.0.1:9222. CHROME_ENV="NAME=VALUE ..." goes to its environment, for the Metal driver's switches. The owner's Chrome and its profile are not touched. Always stop it: that removes the profile as well.
set -eu
here=$(cd "$(dirname "$0")" && pwd); profile=/tmp/y700-chrome; pid=$here/../../local/tunnel.pid
stop() {
    "$here/tablet.sh" "pkill -f 'user-data-dir=$profile'; pkill -f 'caffeinate -d -u -t 900'; sleep 1; rm -rf $profile" || true
    [ ! -f "$pid" ] || { kill "$(cat "$pid")" 2>/dev/null || true; rm -f "$pid"; }
}
case ${1:-} in
start)
    stop
    "$here/tablet.sh" "caffeinate -d -u -t 900 >/dev/null 2>&1 & open \$(for v in ${CHROME_ENV:-}; do printf -- '--env %s ' \$v; done) -na 'Google Chrome' --args --user-data-dir=$profile --remote-debugging-port=9222 \
        --no-first-run --no-default-browser-check --autoplay-policy=no-user-gesture-required --enable-logging about:blank"
    "$here/tablet.sh" -N -L 9222:127.0.0.1:9222 >/dev/null 2>&1 & echo $! > "$pid"
    for _ in $(seq 40); do curl -s -m 1 -o /dev/null http://127.0.0.1:9222/json/version && { echo "ready"; exit; }; sleep 0.5; done
    echo "Chrome does not answer"; exit 1;;
crashes) "$here/tablet.sh" "grep -c 'GPU process exited unexpectedly' $profile/chrome_debug.log || true";;
stop) stop;;
*) echo "chrome.sh start|crashes|stop"; exit 2;;
esac

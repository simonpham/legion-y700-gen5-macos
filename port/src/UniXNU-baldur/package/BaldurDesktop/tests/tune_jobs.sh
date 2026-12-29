#!/bin/bash
# The jobs the start-up script switches off: these two and no other (Apple's protected ones stay on whatever is asked), when launchd knows the user's session. And the note about a locked
# screen: gone as soon as macOS writes it, whatever else is written, and by nobody else.
. "$(dirname "$0")/tune_stand.sh"
fail() { echo "FAIL: $*"; exit 1; }
P=$tmp sh "$tmp/tune.sh" || :
[ "$(cat "$tmp/jobs" 2>/dev/null)" = "disable gui/501/com.apple.DiagnosticsReporter
disable gui/501/org.unixnu.session-restorer" ] || fail "switched off: $(cat "$tmp/jobs" 2>/dev/null)"
rm "$tmp/jobs" "$tmp/asked"; SESSION_AT=1000 P=$tmp sh "$tmp/tune.sh"        # nobody logs in: it ends all the same
[ ! -e "$tmp/jobs" ] || fail "a job of a session that is not there"
[ "$(wc -l < "$tmp/asked")" -le 100 ] || fail "asks for the session for ever"
note="$tmp/prefs/_Library_Preferences_com.apple.loginwindow.autoLoginUserScreenLocked"
P=$tmp sh "$tmp/login-note.sh"; [ ! -e "$note" ] || fail "writes a note where none was: launchd would start it again and again"
echo 1 > "$note"; P=$tmp sh "$tmp/tune.sh"; [ "$(cat "$note")" = 1 ] || fail "tune.sh is a second owner of the note"
P=$tmp sh "$tmp/login-note.sh"; [ "$(cat "$note")" = "-bool false" ] || fail "the note of a locked screen stays"
echo 0 > "$note"; touch -t 202601010000 "$note"; P=$tmp sh "$tmp/login-note.sh"
[ -z "$(find "$note" -newermt 2026-01-02)" ] || fail "writes although nothing is to be changed: launchd would start it again and again"
builder="$here/../../../scripts/build-baldur-boot-runtime.py"
grep -q "'login-note.sh', 'org.unixnu.baldur-login-note', {'WatchPaths': \['/Library/Preferences/com.apple.loginwindow.plist'\]}" "$builder" ||
    fail "the image does not run login-note.sh when the settings change"
echo "the start-up scripts' jobs and the note about a locked screen: ok"

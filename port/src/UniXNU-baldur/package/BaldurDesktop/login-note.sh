#!/bin/sh
# Runs as root when loginwindow's settings change (launchd watches the file) and at every start. Whenever the screen locks, macOS notes it there, and
# a tablet that is then switched off or restarted finds the note at its next start: the automatic login ends at the lock screen, and the login has to
# be started a second time, about 16 s in all. Cleared at the start only, it is a race with loginwindow (4 of 23 starts lost it); so it goes as soon
# as it is written. The screen that is locked now stays locked.
settings=/Library/Preferences/com.apple.loginwindow
/usr/bin/defaults read "$settings" autoLoginUser >/dev/null 2>&1 || exit 0
[ "$(/usr/bin/defaults read "$settings" autoLoginUserScreenLocked 2>/dev/null)" = 1 ] || exit 0
/usr/bin/defaults write "$settings" autoLoginUserScreenLocked -bool false

#!/bin/sh
# Runs as root at every boot (org.unixnu.baldur-desktop): what makes the desktop needlessly slow or gets in the way on this tablet.
# launchd remembers the disabled jobs; the preferences are written once, so later changes in System Settings stay.
done=/private/var/db/.baldur-desktop-tuned-1
reports=/private/var/db/.baldur-old-reports-2
power=/private/var/db/.baldur-power-2
apps=/private/var/db/.baldur-no-relaunch-1
powerkey=/private/var/db/.baldur-power-key-1
spotlight=/private/var/db/.baldur-spotlight-1
receipts=/private/var/db/receipts
user=$(/usr/bin/defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null) || exit 0
uid=$(/usr/bin/id -u "$user") || exit 0
# Films put into the image at build time (BALDUR_DESKTOP_EXTRA) go to /Users/Shared, where Finder shows them; a newer film replaces the old one.
for film in "/Library/Application Support/UniXNU/Desktop"/*.mp4; do
    [ -f "$film" ] || continue
    /usr/bin/cmp -s "$film" "/Users/Shared/$(/usr/bin/basename "$film")" || { /bin/cp "$film" /Users/Shared/ && /bin/chmod 644 "/Users/Shared/$(/usr/bin/basename "$film")"; }
done
# Programs that come as a package (all from the App Store but the first ones, 30 December 2026: "Unable to install"). Apple's installer asks APFS whether the folder
# of the receipts is a firmlink. On a Mac the answer is yes or no; here, with the system and the owner's files in two containers, it is an error, and for a folder
# that is empty but has an attribute (com.apple.provenance) the installer takes that error for its own and gives up. With a file in it, it does not ask.
[ -n "$(/bin/ls -A "$receipts" 2>/dev/null)" ] || /usr/bin/touch "$receipts/.keep"
# Apple's own services for hardware that is not here (prngseedd, modelcatalogd, ModelCatalogAgent) cannot be switched off: macOS protects them.
# launchd takes the wish, and at the next start it writes "Ignoring enabled state due to rootless restrictions" and runs them (29 December 2026).
# The template keeps the display on with "caffeinate -d -i -s", which would also hide from Y700.app whether a film keeps it on. Y700.app turns
# the panel dark when nobody is there; macOS's own display sleep and its screen saver stay off, because both lock the screen and there is no
# keyboard to type the password on. The system does not sleep, unless the image was started with baldur-sleep=2 or 3: without it the board
# cannot wake from that. When it sleeps is then up to the kernel (baldur-sleep-dark) or the menu; macOS's own idle timer stays off.
for plist in $(/usr/bin/grep -l caffeinate /Library/LaunchDaemons/*.plist /Library/LaunchAgents/*.plist 2>/dev/null); do
    label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist" 2>/dev/null) || continue
    /bin/launchctl disable "system/$label"
    /bin/launchctl bootout "system/$label" 2>/dev/null
done
words=$(/usr/sbin/ioreg -p IODeviceTree -n chosen -r -d 1 -w 0 2>/dev/null)
case $words in
    *baldur-sleep=[23]*) /usr/bin/pmset -a sleep 0 disablesleep 0 hibernatemode 0 standby 0 powernap 0 >/dev/null 2>&1 ;;
    *) /usr/bin/pmset -a sleep 0 disablesleep 1 >/dev/null 2>&1 ;;
esac
if [ ! -e "$power" ]; then
    /usr/bin/pmset -a displaysleep 0 lowpowermode 0 >/dev/null 2>&1
    /usr/bin/sudo -H -u "$user" /usr/bin/defaults -currentHost write com.apple.screensaver idleTime -int 0
    /usr/bin/touch "$power"
fi
# Spotlight's index of the owner's files. Off at every start since the first image, from the time when the kernel could not find a file by its number under the
# union of the two volumes (patch 0125 can). baldur-spotlight=1 switches it on, once: whoever wants it off afterwards says so, and it stays off
# (sudo mdutil -i off /System/Volumes/Data). Without the word as before, and the next start with it begins anew.
case $words in
    *baldur-spotlight=1*) [ -e "$spotlight" ] || { /usr/bin/mdutil -i on /System/Volumes/Data >/dev/null 2>&1 && /usr/bin/touch "$spotlight"; } ;;
    *) /usr/bin/mdutil -a -i off >/dev/null 2>&1; /bin/rm -f "$spotlight" ;;
esac
# WindowServer's crashes from the images without a GPU driver: gone once, so every report found later is from a newer image.
if [ ! -e "$reports" ]; then
    for directory in /Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports/Retired; do
        /bin/rm -f "$directory"/WindowServer-*.ips "$directory"/.WindowServer-*.ips
    done
    /usr/bin/touch "$reports"
fi
# The template's zone is US/Pacific; the tablet's Android uses Asia/Shanghai. A zone chosen later in System Settings stays.
case $(/usr/bin/readlink /etc/localtime) in
    *US/Pacific) /bin/ln -sfh /var/db/timezone/zoneinfo/Asia/Shanghai /etc/localtime ;;
esac
as() { /usr/bin/sudo -H -u "$user" "$@"; }
# Setup Assistant, which was skipped, gives the whole system the owner's language: services and the login window take it from here.
if ! /usr/bin/defaults read /Library/Preferences/.GlobalPreferences AppleLanguages >/dev/null 2>&1; then
    language=$(as /usr/bin/defaults read -g AppleLanguages 2>/dev/null | /usr/bin/sed -n 's/^ *"\{0,1\}\([A-Za-z][A-Za-z0-9-]*\)"\{0,1\},\{0,1\}$/\1/p' | /usr/bin/head -1)
    [ -n "$language" ] && /usr/bin/defaults write /Library/Preferences/.GlobalPreferences AppleLanguages -array "$language"
fi
# The kernel's keyboard (TB323FU Keys, 6900:20566) is no keyboard macOS knows: without an answer here, Keyboard Setup Assistant opens at its first
# key ("Your Novatek device cannot be identified"). Keyed "<product>-<vendor>-<country code>"; 40 = ANSI.
for key in 20566-6900-0 20566-6900-33; do
    /usr/bin/defaults read /Library/Preferences/com.apple.keyboardtype keyboardtype 2>/dev/null | /usr/bin/grep -q "\"$key\"" ||
        /usr/bin/defaults write /Library/Preferences/com.apple.keyboardtype keyboardtype -dict-add "$key" -int 40
done
/bin/chmod 644 /Library/Preferences/com.apple.keyboardtype.plist 2>/dev/null
# No apps from the last session at login: a test ends in a sudden restart, so what the test had opened came back at every start. Asked for in
# macOS's own restart window ("reopen windows"), it still works, because that sets TALLogoutSavesState.
if [ ! -e "$apps" ]; then
    as /usr/bin/defaults write com.apple.loginwindow TALLogoutSavesState -bool false
    as /usr/bin/defaults write com.apple.loginwindow LoginwindowLaunchesRelaunchApps -bool false
    /usr/bin/touch "$apps"
fi
if [ "$(as /usr/bin/defaults read com.apple.loginwindow TALLogoutSavesState 2>/dev/null)" != 1 ]; then
    as /usr/bin/defaults -currentHost delete com.apple.loginwindow TALAppsToRelaunchAtLogin 2>/dev/null
    restorer=disable    # UniXNU's own helper keeps a second list and opened Messages and Notes at every login (test 47).
else
    restorer=enable
fi
# A long press of the power key opens macOS's window with Restart, Sleep and Shut Down after a second and a quarter (loginwindow reads this at
# every press; package/BaldurPlatform/PowerKey.h). With yes, as on Apple's laptops, it would put the tablet to sleep, which cannot wake from that.
if [ ! -e "$powerkey" ]; then
    /usr/bin/defaults write /Library/Preferences/com.apple.loginwindow PowerButtonSleepsSystem -bool false &&
        as /usr/bin/defaults write com.apple.loginwindow PowerButtonSleepsSystem -bool false && /usr/bin/touch "$powerkey"
fi
# AirDrop between two devices that know pairing codes (macOS 27) goes through the account's list of devices, and joining that takes a Secure Enclave.
# So this tablet found the other device on the radio and dropped it: "supports PIN pair, so it should be discovered over Rapport". Without codes it
# asks the device itself, as before macOS 27. Written only if nobody has chosen; to have codes again: the same command with true. (From
# yzddmr6/onepluspad-2pro-macos and MiaM1ku/Y700-5th-Gen-macOS.)
/usr/bin/defaults read /Library/Preferences/com.apple.Sharing PINPairingAirDrop >/dev/null 2>&1 ||
    /usr/bin/defaults write /Library/Preferences/com.apple.Sharing PINPairingAirDrop -bool false
if [ ! -e "$done" ]; then
    as /usr/bin/defaults write com.apple.CrashReporter DialogType none
    as /usr/bin/defaults write -g NSAutomaticWindowAnimationsEnabled -bool false
    as /usr/bin/defaults write com.apple.dock launchanim -bool false
    as /usr/bin/defaults write com.apple.dock expose-animation-duration -float 0
    /usr/bin/touch "$done"
    /usr/bin/logger -t BaldurDesktop "tuned for $user"
fi
# The jobs of the user's session. launchd knows that session only from the login on, a few seconds after this script starts; before that it answers
# "could not find domain" and forgets the wish. DiagnosticsReporter, which macOS does not protect, opens a window about old crash reports at every
# login; the reports themselves are still written.
waited=0
until /bin/launchctl print "gui/$uid" >/dev/null 2>&1; do
    [ "$waited" -lt 120 ] || exit 0
    /bin/sleep 2
    waited=$((waited + 2))
done
/bin/launchctl disable "gui/$uid/com.apple.DiagnosticsReporter"
/bin/launchctl "$restorer" "gui/$uid/org.unixnu.session-restorer"
# baldur-sample=1, for a measurement: what WindowServer does while nothing on the screen changes, twice, 5 s each. Only root may look into it. The files
# hold names of functions and nothing of the owner's; they lie where the owner can read them, the last start's are replaced.
case $words in
    *baldur-sample=1*)
        for n in 1 2; do
            /bin/sleep 100
            /usr/bin/sample WindowServer 5 -mayDie -file "/Users/Shared/baldur-windowserver-$n.txt" >/dev/null 2>&1
            /bin/chmod 644 "/Users/Shared/baldur-windowserver-$n.txt"
        done ;;
esac

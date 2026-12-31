# Read by the tests of the start-up scripts: tune.sh and login-note.sh in $tmp, with every system tool replaced by a stand-in. Only `defaults`
# remembers, in one file per domain and key, and launchctl, in $tmp/jobs. Run them with P=$tmp.
set -eu
here=$(cd "$(dirname "$0")" && pwd); tmp=$(mktemp -d); trap 'rm -r "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/prefs" "$tmp/db"
cat > "$tmp/bin/defaults" <<'IN'
#!/bin/bash
[ "${1:-}" = -currentHost ] && shift
f="$P/prefs/$(printf '%s' "${2:-}" | tr / _).${3:-}"
case $1 in
    read) case ${3:-} in autoLoginUser) echo tester ;; *) [ -f "$f" ] && cat "$f" ;; esac ;;
    write) shift 3; echo "$*" > "$f" ;;
    delete) rm -f "$f" ;;
esac
IN
# The user's session is there from the third question on; before that launchctl fails and forgets, as macOS's does. Its list is one file.
cat > "$tmp/bin/launchctl" <<'IN'
#!/bin/bash
echo "$*" >> "$P/launchctl"
case "$1 $2" in
    "print gui/501") echo x >> "$P/asked"; [ "$(wc -l < "$P/asked")" -ge "${SESSION_AT:-3}" ] || exit 112 ;;
    disable\ gui/501/*|enable\ gui/501/*) [ "$(cat "$P/asked" 2>/dev/null | wc -l)" -ge "${SESSION_AT:-3}" ] || exit 112 ;;
esac
case $1 in disable|enable) echo "$1 $2" >> "$P/jobs" ;; esac
exit 0
IN
cat > "$tmp/bin/sudo" <<'IN'
#!/bin/bash
while [ $# -gt 0 ]; do case $1 in -H) shift ;; -u) shift 2 ;; *) break ;; esac; done
exec "$@"
IN
printf '#!/bin/bash\ncat "$P/chosen" 2>/dev/null || true\n' > "$tmp/bin/ioreg"            # the boot words
printf '#!/bin/bash\necho "$*" >> "$P/mdutil"\n[ ! -e "$P/mdutil-fails" ]\n' > "$tmp/bin/mdutil"
printf '#!/bin/bash\necho "$1 $2 ${@: -1}" >> "$P/sampled"\n' > "$tmp/bin/sample"
for t in pmset PlistBuddy logger readlink chmod ln cp killall sleep; do printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$t"; done
echo '#!/bin/sh' > "$tmp/bin/id"; echo 'echo 501' >> "$tmp/bin/id"
for t in touch rm grep sed head cmp basename ls; do ln -s "$(command -v $t)" "$tmp/bin/$t"; done
chmod +x "$tmp"/bin/{defaults,sudo,launchctl,pmset,mdutil,sample,PlistBuddy,ioreg,logger,readlink,chmod,ln,cp,killall,sleep,id}
for script in tune.sh login-note.sh; do
    sed -E "s#/usr/(bin|sbin|libexec)/#$tmp/bin/#g; s#(^|[ (\"])/bin/#\1$tmp/bin/#g; s#/private/var/db/#$tmp/db/#g; s#/Library/Logs#$tmp/logs#g; s#/Library/Launch#$tmp/Launch#g; s#\"/Library/Application Support#\"$tmp/none#g" \
    "$here/../$script" > "$tmp/$script"
    if grep -nE '(^|[ (])/(usr/)?s?bin/' "$tmp/$script" | grep -v '^1:'; then echo "a system tool would really run"; exit 1; fi
done

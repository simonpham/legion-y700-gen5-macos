#!/bin/bash
# tools/live/tablet.sh "bash -s 2d" < tools/live/refused.sh: what our Metal driver refused in that time (textures, pipelines), by program and kind, with how often.
# Every refusal is a picture, a filter or a recording that some program could not make.
/usr/bin/log show --last "${1:-1d}" --style compact --predicate 'subsystem == "org.unixnu.nativemetal" AND eventMessage CONTAINS "-> nil"' 2>/dev/null |
    awk 'NR>1 {sub(/^[^ ]+ [^ ]+ +[A-Za-z]+ +/, ""); split($0, a, "["); p=a[1]; sub(/^[^]]*\] *(\[[^]]*\] *)?/, ""); gsub(/[0-9]+x[0-9]+ /, "WxH "); gsub(/detail=.*/, ""); k=p " | " substr($0,1,190); n[k]++} END {for (k in n) print n[k], k}' |
    sort -rn | head -"${2:-40}"

#!/bin/bash
# tools/live/soak.sh start SECONDS | show | stop: what grows while the tablet runs for hours? Every SECONDS one line in ~/.y700/soak.txt on the tablet:
# time, uptime, wired and compressed memory, swap (MB), processes, threads, open files, then the memory (MB) and the processor time (s) of the programs that
# talk to our drivers. `show` compares the first line after the start's rush (20 minutes) with the last one. It asks for nothing that wakes the display.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
case ${1:-} in
start) { sed "s/@S@/${2:?seconds}/" <<'IN'; } | "$here/tablet.sh" 'cat > ~/.y700/soak.run; pkill -f soak.run || true; : > ~/.y700/soak.txt; (nohup bash ~/.y700/soak.run >/dev/null 2>&1 &); sleep 1; pgrep -f soak.run | head -1'
up() { echo $(( $(date +%s) - $(sysctl -n kern.boottime | sed 's/.* sec = \([0-9]*\).*/\1/') )); }
while :; do
  v=$(vm_stat | awk '/wired down/{w=$4} /occupied by compressor/{c=$5} END{printf "wired=%d comp=%d", w*4096/1048576, c*4096/1048576}')
  p=$(ps -Aceo rss,time,comm | awk 'function s(t,a,b){split(t,a,":"); return a[1]*60+a[2]} NR>1{n=$3; for(i=4;i<=NF;i++) n=n"_"$i; if(n ~ /^(kernel_task|WindowServer|launchd|bluetoothd|airportd|wifip2pd|coreaudiod|locationd|powerd|corebrightnessd|Y700|baldur.*|Baldur.*|VTDecoderXPCService|sysmond|logd|tccd)$/) {m[n]+=$1/1024; c[n]+=s($2)}} END{for(n in m) printf " %s=%d/%d", n, m[n], c[n]}')
  echo "$(date +%T) up=$(up) $v swap=$(sysctl -n vm.swapusage | sed 's/.*used = \([0-9.]*\)M.*/\1/') procs=$(ps -A | wc -l | tr -d ' ') threads=$(ps -AM | wc -l | tr -d ' ') files=$(sysctl -n kern.num_files)$p" >> ~/.y700/soak.txt
  sleep @S@
done
IN
;;
show) "$here/tablet.sh" 'cat ~/.y700/soak.txt' | awk '{for(i=2;i<=NF;i++){split($i,k,"="); v[k[1]]=k[2]} if(!f && v["up"]>=1200){f=1; for(x in v) a[x]=v[x]; t=v["up"]} n++}
  END{if(!f){print "no line after 20 minutes yet, " n " lines"; exit} h=(v["up"]-t)/3600; printf "from %d to %d s, %.1f h, %d lines (program: memory in MB, processor time in s)\n",t,v["up"],h,n; for(x in v) if(x!="up" && a[x]!=v[x]) print "  " x ": " a[x] " -> " v[x]}' | sort ;;
stop) "$here/tablet.sh" 'pkill -f soak.run; tail -1 ~/.y700/soak.txt | cut -c1-200' ;;
*) sed -n 2,5p "$0"; exit 2 ;;
esac

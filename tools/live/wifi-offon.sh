#!/bin/bash
# tools/live/wifi-offon.sh TIMES [OFF_SECONDS]: Wi-Fi off and on from the tablet itself, as the menu's switch does it (backlog item 36). Prints how long each "on" took until
# the router answered. The guard (guard.sh) must run: it restarts the tablet when the network stays away.
cd "$(dirname "$0")/../.." || exit 1
times=${1:?TIMES} off=${2:-8}
tools/live/tablet.sh 'cat > ~/.y700/wifi-offon.run' <<'RUN'
#!/bin/bash
times=$1 off=$2; dev=$(route -n get default | awk '/interface/{print $2}'); router=$(route -n get default | awk '/gateway/{print $2}')
for i in $(seq $times); do
  networksetup -setairportpower $dev off; sleep $off; p=$(networksetup -getairportpower $dev | awk '{print $NF}')
  s=$(perl -MTime::HiRes=time -e 'print time'); networksetup -setairportpower $dev on
  for k in $(seq 300); do ping -c1 -t1 $router >/dev/null 2>&1 && break; sleep 0.2; done
  perl -MTime::HiRes=time -e 'printf "%d: was %s, network again after %.1f s\n", $ARGV[0], $ARGV[1], time-$ARGV[2]' $i $p $s; sleep 5
done
echo finished
RUN
tools/live/tablet.sh "nohup bash ~/.y700/wifi-offon.run $times $off > ~/.y700/wifi-offon.txt 2>&1 < /dev/null & sleep 0.3; echo started"

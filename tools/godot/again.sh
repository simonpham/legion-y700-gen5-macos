# again.sh TIMES DEMO [NAME=VALUE...] (tablet): the same demo TIMES times, three at once; prints how often each picture came out. A picture that is wrong now and then shows here.
cd ~/.y700/games/godot; n=$1 d=$2; shift 2; [ $# -gt 0 ] && export "$@"; export TRY=${TRY-1} LIMIT=${LIMIT:-60}; rm -rf again; mkdir -p again
seq $n | xargs -P ${AT_ONCE:-3} -I{} sh -c 'bash shots.sh $PWD $PWD/again/{} ${FRAMES:-60} '$d' > again/{}.r 2>&1'
for i in $(seq $n); do echo "$(md5 -q again/$i/$d.png | cut -c1-8)"; done | sort | uniq -c; cat again/*.r | awk '{print $3}' | tr '\n' ' '; echo

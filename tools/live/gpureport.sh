#!/bin/bash
# tools/live/gpureport.sh [SECONDS]: does macOS see the same graphics load as our own meter? (backlog item 89) Reads the accelerator's PerformanceStatistics, every
# program's AppUsage and debug.baldur_gpu_programs before and after SECONDS, and compares them; then reads the registry 300 times from three programs at once and says
# what the kernel's memory did. Put a load on first: tools/live/chrome.sh start and a page. Changes nothing on the tablet.
here=$(cd "$(dirname "$0")" && pwd); s=${1:-15}
"$here/tablet.sh" "bash -s $s" <<'ON' | python3 -I -c '
import re,sys
t=sys.stdin.read(); parts=re.split(r"(?m)^#(\w+)\n",t); d={}
for k,v in zip(parts[1::2],parts[2::2]): d.setdefault(k,[]).append(v)
def app(v):
    r={}; n=0
    for c in re.split(r"(?m)^.*\+-o AGXDeviceUserClient",v)[1:]:
        p=re.search(r"\"IOUserClientCreator\" = \"pid (\d+), ([^\"]*)\"",c); a=re.search(r"\"accumulatedGPUTime\"=(\d+)",c); n+=1
        if p and a: k=(int(p[1]),p[2]); r.setdefault(k,[]).append(int(a[1])/1e6)
    return r,n
def own(v): return {int(m[1]):int(m[2]) for m in re.finditer(r"(?m)^(-?\d+) (\d+) \d+ \d+ \d+ ",v)}
(a,n),(b,_)=app(d["app"][0]),app(d["app"][1]); x,y=own(d["own"][0]),own(d["own"][1]); ms=(int(d["clock"][1])-int(d["clock"][0]))/1e6
print(f"{n} connections, {sum(map(len,a.values()))} of them tell a time, {sum(len(v)>1 for v in a.values())} programs tell it twice")
rows=sorted(((sum(b[k])-sum(a.get(k,[0])),y.get(k[0],0)-x.get(k[0],0),k[1]) for k in b),reverse=True)
for m,o,name in rows[:5]: print(f"{name[:24]:24} macOS sees {100*m/ms:5.1f} %   our meter {100*o/ms:5.1f} %")
k=y.get(0,0)-x.get(0,0); print(f"turning the pictures (no program): {100*k/ms:.1f} %")
print("total, macOS: "+", ".join(re.findall(r"\"Device Utilization %\"=(\d+)"," ".join(d["perf"])))+" %; our meter:",round(100*sum(y[p]-x.get(p,0) for p in y)/ms),"%")
print("".join(d["stress"]).strip())
'
look() { echo "#clock"; perl -MTime::HiRes=clock_gettime,CLOCK_MONOTONIC -e 'printf "%d\n", clock_gettime(CLOCK_MONOTONIC)*1e9'; echo "#app"; ioreg -r -c AGXDeviceUserClient -l -w0; echo "#own"; sysctl -n debug.baldur_gpu_programs; }
perf() { echo "#perf"; ioreg -r -c AGXAccelerator -d 1 -w0 | grep PerformanceStatistics; }
free() { zprint 2>/dev/null | awk '/OSDictionary|OSNumber|OSArray|OSString|kalloc.type.*IOKit/ {t+=$7} END {print t+0}'; }
look; perf >/dev/null; sleep $(($1/3)); perf; sleep $(($1/3)); perf; sleep $(($1/3)); perf; look
echo "#stress"; f=$(free); b=$(date +%s)
for k in 1 2 3; do (for i in $(seq 100); do ioreg -r -c AGXAccelerator -d 2 -l -w0 >/dev/null; done) & done; wait
echo "300 reads in $(($(date +%s)-b)) s, the kernel's dictionaries and numbers: $f before, $(free) after; $(uptime)"
ON

#!/bin/bash
# ponlog.sh [ENTRIES]: the power chip's own log (PMK8850, memory blocks 0x74 and 0x75), which outlives every restart: why the tablet started, went off, and what the chip found wrong.
# In Android its own driver has it decoded: /sys/kernel/debug/ipc_logging/pmic_pon/log (root). No times in it; Android's own ending fills it with FAULT/UVLO/SMPL rounds.
# Read only, through the lab of a test image (baldur-powerlab=1). The layout as in MiaM1ku's PonLog.h (facts of the vendor's pmic-pon-log.c): four bytes an entry, state event high low.
cd "$(dirname "$0")/../.." || exit 1; raw=$(mktemp)
perl -e 'alarm 25; exec @ARGV' tools/live/tablet.sh 'for a in "74 45 3" "74 4b 75" "75 4b 75"; do sysctl -w "debug.baldur_powerlab=pmic $a" >/dev/null; echo "@"; sysctl -n debug.baldur_powerlab; done' > $raw
python3 -I - "${1:-24}" $raw <<'PY'
import sys
parts=[[int(w,16) for w in p.split() if len(w)==2] for p in open(sys.argv[2]).read().split('@')[1:]]
if [len(p) for p in parts]!=[3,117,117]: print('not read:',open(sys.argv[2]).read()[:200]); sys.exit(1)
(banks,reg,bank),ring=parts[0],parts[1]+parts[2]
count=(banks+1) if banks<2 else 0; size=117*count
if not count or not 0x4b<=reg<0x4b+117 or bank>=count: print('head makes no sense:',parts[0]); sys.exit(1)
at=bank*117+reg-0x4b
trig={0x0080:'power key held',0x0081:'volume down held',0x0082:'POWER AND VOLUME DOWN held (the owner)',0x0083:'the power chip\'s watchdog',0x0084:'the processor let go (ps-hold)',0x0085:'software',0x0086:'volume down',0x0087:'power key',0x0621:'clock',0x0640:'supply came back',0x18c0:'cable',0x71c2:'charger',0x81c2:'charger'}
typ={1:'warm',4:'off',7:'hard'}
for back in range(min(int(sys.argv[1]),size//4)-1,-1,-1):
    s,e,h,l=[ring[(at+2*size-4*(back+1)+i)%size] for i in range(4)]; d=h<<8|l
    if not s|e|h|l: continue
    say={1:'START by '+trig.get(d,'%04x'%d),6:'RESET by '+trig.get(d,'%04x'%d),7:'kind of reset: '+typ.get(l,'%02x'%l),9:'fault, chip 0: %04x'%d,10:'fault 3: %04x'%d,3:'values loaded',8:'warm starts so far: %d'%d,12:'reset from the ground up',13:'supplies come up',14:'started',15:'waits for the processor',0x20:'supplies checked: %04x'%d}.get(e)
    if say is None: say='fault, chip %d: %04x'%(e-15,d) if 0x10<=e<=0x1c else 'event %02x: %04x'%(e,d)
    print('%2d back  state %02x  %s'%(back,s,say))
PY

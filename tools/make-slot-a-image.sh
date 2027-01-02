#!/bin/bash
# Turn the port's freshly built boot.img into an image for boot_a and check it. usage: make-slot-a-image.sh NAME  -> images/NAME.img
# Which macOS: BALDUR_MACOS, as for the build (the port's tools/macos-build.sh). images/DISKS keeps it, because an image belongs to that macOS's file.
set -euo pipefail
cd "$(dirname "$0")/.."; umask 077
PORT=port; source $PORT/tools/macos-build.sh; O=$PORT/$MACOS_OUT; OUT=images/$1.img
[ ! -e "$OUT" ] || { echo "$OUT exists"; exit 1; }
K=$(mktemp); trap 'rm -f "$K"' EXIT
python3 -I - $O/boot/boot.img "$K" <<'PY'
import struct,sys
d=open(sys.argv[1],'rb').read(); assert d[:8]==b'ANDROID!'; k=struct.unpack('<I',d[8:12])[0]; open(sys.argv[2],'wb').write(d[4096:4096+k])
PY
python3 -I src/joonhoekim__tb323fu-linux/tools/boot-repack-kernel.py images/stock-boot_a.img "$K" "$OUT" | grep -E "^kernel|^size" || true
python3 -I - "$OUT" images/stock-boot_a.img $O/payload/payload.img $PORT/$MACOS_DISK/extents.txt $O/boot/boot.json <<'PY' || { rm -f "$OUT"; exit 1; }
import hashlib,json,struct,sys,zlib
new,stock,payload,ext,js=sys.argv[1:]; d=open(new,'rb').read(); s=open(stock,'rb').read(); p=open(payload,'rb').read()
def need(ok,what):
    print(('ok    ' if ok else 'WRONG ')+what)
    if not ok: sys.exit(1)
need(len(d)==len(s),'same size as the partition')
k=struct.unpack('<I',d[8:12])[0]; z=zlib.decompressobj(31); x=z.decompress(d[4096:4096+k]); need(z.eof and x[56:60]==b'ARMd','kernel part unpacks, %.1f MB packed'%(k/1e6))
f=struct.unpack('>QQ',d[-44:-28]); g=struct.unpack('>QQ',s[-44:-28]); need(d[f[0]:sum(f)]==s[g[0]:sum(g)],"Lenovo's vbmeta kept")
rows=[l.split() for l in open(ext) if len(l.split())==4]; t=b''.join(struct.pack('<3I',*(int(v)//4096 for v in r[:3])) for r in rows)
need(p.count(t)==1,"position of this tablet's macOS file is in it")
import re
print('      settings:',' '.join(sorted({m.decode() for m in re.findall(rb'(?:data-(?:reset|persist)|baldur-(?:usb|wifi|audio|bt|battery))=\d',p)})))
PY
(cd images && grep -v " $1.img\$" SHA256SUMS > .sums || true; shasum -a 256 "$1.img" >> .sums; mv .sums SHA256SUMS
  grep -sv "^$1.img " DISKS > .disks || true; echo "$1.img $MACOS" >> .disks; mv .disks DISKS)
echo "$OUT ready"

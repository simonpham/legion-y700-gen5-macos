#!/usr/bin/env python3
"""carve-lab.py REGION_BIN OUT_DIR: reports of an EARLIER run from a raw copy of the report area, whose index a later start has emptied (port: tools/pull-lab.py
reads only the last run). OUT_DIR must exist. The files are private."""
import re,sys,zlib,os
d=open(sys.argv[1],'rb').read(); out=sys.argv[2]; os.umask(0o077)
names=(b'system.txt',b'processes.txt',b'gpu-programs.txt',b'hardware.txt',b'bluetooth.txt',b'crashes.tar.gz',b'log.txt.gz')
at=[]
for i in range(16384,len(d),4096):
    for n in names:
        if d.startswith(n+b'\n',i): at.append((i,n)); break
at.append((len(d),b'end')); up='????'
for (i,n),(j,_) in zip(at,at[1:]):
    body=d[i+len(n)+1:j]
    if n==b'system.txt':
        m=re.match(rb'(\d+:\d\d)\s+up (.*?),\s+\d+ user',body); clock=m.group(1).decode().replace(':','') if m else '?'; up=m.group(2).decode() if m else '?'
    if n==b'log.txt.gz':
        z=zlib.decompressobj(31)
        try: body=z.decompress(body)
        except zlib.error as e: print('bad gzip',clock,e); continue
        n=b'log.txt'
    elif n!=b'crashes.tar.gz': body=body.rstrip(b'\0')
    open(f'{out}/{clock}-{n.decode()}','wb').write(body)
    print(clock,up,n.decode(),len(body))

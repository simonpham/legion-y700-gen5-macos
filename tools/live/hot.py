# hot.py SAMPLE [N]: a profile of /usr/bin/sample as shares of the busy time: by library, by function (its own time), and by what our Metal driver was asked for
import re,sys,collections
t=open(sys.argv[1],errors='replace').read(); n=int(sys.argv[2]) if len(sys.argv)>2 else 30
body=t[t.index('Call graph'):t.index('Total number in stack')]; rows=[]
for l in body.split('\n'):
    m=re.match(r'^([ +!:|]*)(\d+) (.*)$',l)
    if m: rows.append((len(m[1]),int(m[2]),m[3]))
wait=re.compile(r'^(mach_msg2_trap|__psynch|kevent|semaphore_|__workq_kernreturn|__select|swtch|__ulock_wait)')
img,own,incl=collections.Counter(),collections.Counter(),collections.Counter(); tot=0; path=[]
for i,(d,c,x) in enumerate(rows):
    path=[p for p in path if p[0]<d]; f=re.sub(r'  \(in.*','',x); im=re.search(r'\(in ([^)]+)\)',x); im=im[1] if im else '?'
    path.append((d,f,im)); kids=0; j=i+1; k=rows[j][0] if j<len(rows) and rows[j][0]>d else None
    while k is not None and j<len(rows) and rows[j][0]>d:
        kids+=rows[j][1]*(rows[j][0]==k); j+=1
    s=c-kids
    if s<=0 or wait.search(x): continue
    tot+=s; img[im]+=s; own[(im,f[:84])]+=s
    for g in {(p[2],p[1][:84]) for p in path if 'NMAdreno' in p[2] or 'nm_' in p[1]}: incl[g]+=s
print('busy samples',tot,'of',max(c for _,c,_ in rows),'moments')
for name,c in (('library',img),('own time',own),('in our driver, with all it calls',incl)):
    print('==',name)
    for k,v in c.most_common(12 if c is img else n): print(f'{v*100/max(tot,1):5.1f} %',k if isinstance(k,str) else f'{k[0][:22]:22} {k[1]}')

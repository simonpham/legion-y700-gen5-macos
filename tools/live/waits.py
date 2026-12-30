# waits.py SAMPLE: what each thread of a /usr/bin/sample file waits for: per thread the share of its moments in a wait or at work, and for each wait the last calls of ours above it
import re,sys,collections
t=open(sys.argv[1],errors='replace').read(); body=t[t.index('Call graph'):t.index('Total number in stack')]
wait=re.compile(r'^(mach_msg2_trap|__psynch\w*|kevent\w*|semaphore_\w*|__workq_kernreturn|__select|swtch\w*|__ulock_wait\w*|__semwait\w*|iokit_user_client_trap|mach_msg_trap)')
rows=[]
for l in body.split('\n'):
    m=re.match(r'^([ +!:|]*)(\d+) (.*)$',l)
    if m: rows.append((len(m[1]),int(m[2]),m[3]))
thread=None; out=collections.OrderedDict(); path=[]
for i,(d,c,x) in enumerate(rows):
    if x.startswith('Thread_'): thread=x[:70]; out[thread]=[c,collections.Counter()]; path=[]; base=d; continue
    if thread is None: continue
    path=[p for p in path if p[0]<d]; f=re.sub(r'  \(in.*','',x); im=re.search(r'\(in ([^)]+)\)',x); path.append((d,f,im[1] if im else '?'))
    kids=0; j=i+1; k=rows[j][0] if j<len(rows) and rows[j][0]>d and not rows[j][2].startswith('Thread_') else None
    while k is not None and j<len(rows) and rows[j][0]>d and not rows[j][2].startswith('Thread_'):
        if rows[j][0]==k: kids+=rows[j][1]
        j+=1
    own=c-kids
    if own<=0: continue
    w=wait.match(f); names=[p for p in path if p[2] not in ('libsystem_kernel.dylib','libsystem_pthread.dylib','CoreFoundation','AppKit','HIToolbox','dyld','libdispatch.dylib','Foundation','libc++.1.dylib')]
    ours=[p for p in names if p[2]=='NMAdrenoMetal']; show=ours[-2:] if ours else names[-1:]
    out[thread][1][(w[1] if w else 'AT WORK',' < '.join(f'{p[1][:60]}' for p in reversed(show)))]+=own
for th,(c,n) in out.items():
    busy=sum(v for (w,_),v in n.items() if w=='AT WORK')
    if c<20 or (busy<c*0.02 and not any('NM' in k[1] or 'nm_' in k[1] for k in n)): continue
    print(f'== {th}: {100*busy//c} % at work of {c}')
    for (w,f),v in n.most_common(9): print(f'   {100*v/c:5.1f} %  {w:22} {f}')

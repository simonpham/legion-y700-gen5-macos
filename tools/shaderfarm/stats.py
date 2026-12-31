#!/usr/bin/env python3
# stats.py BEFORE AFTER: two outputs of shaderfarm with FARM_STATS=1 compared: how many shaders became different machine code, their instructions, registers and
# the memory they use for want of registers. Run with python3 -I.
import sys
def read(path):
    rows, failed, seen = {}, set(), {}
    for line in open(path, encoding='utf-8', errors='replace'):
        if line.startswith('STAT '):
            w = line.split()
            if len(w) < 9: continue
            key = (w[1], ' '.join(w[2:-6]), w[-6]); n = seen[key] = seen.get(key, 0) + 1
            rows[key + (n,)] = [int(x) for x in w[-5:-1]] + [w[-1]]
        elif line.startswith('FAILED '): failed.add(line.strip())
    return rows, failed
(a, fa), (b, fb) = read(sys.argv[1]), read(sys.argv[2])
both = sorted(set(a) & set(b)); print(f'{len(a)} and {len(b)} shaders, {len(both)} in both; failures {len(fa)} and {len(fb)}, new ones {len(fb - fa)}')
for line in sorted(fb - fa)[:10]: print('  NEW FAILURE', line[:200])
for kind, name in (('v', 'vertex'), ('f', 'fragment'), ('c', 'compute')):
    k = [x for x in both if x[2] == kind]; d = [x for x in k if a[x][4] != b[x][4]]
    if not k: continue
    tot = lambda r, i, l: sum(r[x][i] for x in l)
    print(f'{name}: {len(d)} of {len(k)} differ; their instructions {tot(a,0,d)} -> {tot(b,0,d)}; memory for registers {tot(a,1,d)} -> {tot(b,1,d)} bytes '
          f'({sum(a[x][1]>0 for x in d)} -> {sum(b[x][1]>0 for x in d)} shaders); full registers {tot(a,2,d)} -> {tot(b,2,d)}, half {tot(a,3,d)} -> {tot(b,3,d)}')
d = [x for x in both if a[x][4] != b[x][4]]
for title, i in (('instructions', 0), ('memory for registers', 1), ('full registers', 2)):
    o = sorted(d, key=lambda x: b[x][i] - a[x][i]); show = [x for x in o[:4] + o[-4:] if a[x][i] != b[x][i]]
    print(f'most changed, {title}:')
    for x in show: print(f'  {a[x][i]:7} -> {b[x][i]:7}  {x[2]} {x[0]} {x[1][:90]}')

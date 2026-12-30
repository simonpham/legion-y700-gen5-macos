# What the chip is told for every draw of the rig's command streams (Adreno 840).
#   draws.py FILE.rd...            one line for each draw
#   draws.py --check FOLDER        FOLDER/NAME-N.rd of the checks below (rig.sh check makes them): right or wrong, exit 1
# Follows the calls of other streams and the state groups, as far as a file has them: with NM_DISABLE_SDS=1 it has everything.
import collections, glob, os, struct, sys
Draw = collections.namedtuple('Draw', 'kind corner fill line samples near half')
KINDS = {2: 'lines', 3: 'line strip', 4: 'triangles', 5: 'fan', 6: 'strip', 7: 'line loop', 9: 'points'}
real = lambda v: struct.unpack('<f', struct.pack('<I', v & 0xffffffff))[0]

def draws(path):
    data, at, memory, calls, va = open(path, 'rb').read(), 0, {}, [], None
    while at + 8 <= len(data):
        kind, size = struct.unpack_from('<II', data, at); at += 8
        if kind == 0xffffffff: continue
        body = data[at:at + size]; at += size
        if kind == 3: lo, _, hi = struct.unpack('<III', body[:12]) if size >= 12 else (*struct.unpack('<II', body[:8]), 0); va = lo | hi << 32     # RD_GPUADDR
        elif kind == 12 and va is not None: memory[va] = body; va = None                    # RD_BUFFER_CONTENTS
        elif kind == 6: lo, n, hi = struct.unpack('<III', body[:12]); calls.append((lo | hi << 32, n))      # RD_CMDSTREAM_ADDR
    def words(start, n):
        for a, b in memory.items():
            if a <= start and start + n * 4 <= a + len(b): return struct.unpack_from(f'<{n}I', b, start - a)
        return ()       # not in the file
    regs, groups, out = {}, {}, []
    def run(w, into):
        i = 0
        while i < len(w):
            head = w[i]
            if head >> 28 == 4:
                n = head & 0x7f
                for k in range(n): into[(head >> 8 & 0x3ffff) + k] = w[i + 1 + k]
            elif head >> 28 == 7:
                n, op = head & 0x7fff, head >> 16 & 0x7f; p = w[i + 1:i + 1 + n]
                if op in (0x5c, 0x5d):                              # CP_CONTEXT_REG_BUNCH
                    for k in range(op & 1, n - 1, 2): into[p[k] & 0x3ffff] = p[k + 1]
                elif op in (0x3f, 0x37, 0x57, 0x3e) and n >= 3: run(words(p[0] | p[1] << 32, p[2] & 0xfffff), into)      # another stream
                elif op == 0x43:                                    # CP_SET_DRAW_STATE
                    for k in range(0, n - 2, 3):
                        if p[k] & 0x40000: groups.clear()
                        elif p[k] & 0x20000 or not p[k] & 0xffff: groups.pop(p[k] >> 24 & 31, None)
                        else: state = {}; run(words(p[k + 1] | p[k + 2] << 32, p[k] & 0xffff), state); groups[p[k] >> 24 & 31] = state
                elif op in (0x38, 0x24, 0x28, 0x2a, 0x22):
                    now = dict(regs)
                    for state in groups.values(): now.update(state)
                    g = now.get; corner = g(0x9b01, 0)
                    if (corner ^ g(0x930f, 0)) & 3: sys.exit(f'{path}: PC_CNTL and VPC_PC_CNTL do not agree')
                    out.append(Draw(KINDS.get(p[0] & 0x3f, p[0] & 0x3f), 'last' if corner & 2 else 'first', ('?', 'points', 'lines', 'full')[g(0x930e, 0) & 3], (g(0x8209, 0) >> 3 & 0xff) / 2,
                                    g(0x8865, 0) >> 16 & 0xffff, round(real(g(0x82d4, 0)), 4), round(real(g(0x82d5, 0)), 4)))
                elif op == 0x33: out.append(None)                   # CP_EXEC_CS: a compute job
            else: n = 0
            i += n + 1
    for start, n in calls: run(words(start, n), regs)
    return out

def one(folder, name):      # the draws of a check, all its files in order, and the number of its jobs
    files = sorted(glob.glob(f'{glob.escape(folder)}/{glob.escape(name)}-*.rd'), key=lambda f: int(f.rsplit('-', 1)[1][:-3]))
    every = [d for f in files for d in draws(f)]
    return [d for d in every if d], every.count(None)

def check(folder):
    wrong = 0
    def want(what, have, should):
        nonlocal wrong
        if have != should: wrong += 1; print(f'WRONG {what}: {have}, not {should}')
    d, jobs = one(folder, 'flat-4.1')       # four draws with OpenGL's corner, four with the first
    want('flat, corners', [x.corner for x in d], ['last'] * 4 + ['first'] * 4); want('flat, jobs', jobs, 0)
    d, jobs = one(folder, 'samples-4.1')    # the picture is cleared by a draw of the renderer before most of them
    want('sample masks', [hex(x.samples) for x in d if x.corner == 'last'], ['0xffff', '0xfff3', '0xfff1', '0xfff0', '0xfff3', '0xfffe', '0xffff']); want('samples, jobs', jobs, 0)
    d, _ = one(folder, 'range-4.1')         # six sheets, then two clears of a part, which carry the depth itself
    want('depth ranges', [(x.near, x.half) for x in d], [(0.5, 0.5), (0.5, 0.25), (0.5, 0.25), (0.5, -0.5), (0.5, 0.5), (0.5, 0.5), (0.0, 1.0), (0.0, 1.0)])
    d, _ = one(folder, 'lines-2.1'); want('widths of lines', [x.line for x in d], [1.0, 5.0])
    d, _ = one(folder, 'points-4.1'); want('points', [x.kind for x in d], ['points'] * 5)
    print('draws: every one as OpenGL asked' if not wrong else f'draws: {wrong} WRONG'); return 1 if wrong else 0

if sys.argv[1] == '--check': sys.exit(check(sys.argv[2]))
for f in sys.argv[1:]:
    print(os.path.basename(f))
    for d in draws(f): print('  a compute job' if d is None else f'  {d.kind}: corner {d.corner}, fill {d.fill}, line {d.line}, samples {d.samples:#x}, depth {d.near}{d.half:+}*z')

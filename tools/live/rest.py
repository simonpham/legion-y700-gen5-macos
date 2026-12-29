#!/usr/bin/env python3
"""tools/live/rest.py [KERNEL_SYMBOLS] < what rest.sh collected: the difference of its two looks, as text. KERNEL_SYMBOLS: logs/symbols/kernel-buildN, for the names of functions."""
import bisect, collections, re, subprocess, sys

LINES = {27: 'timer', 173: 'Wi-Fi', 115: 'display', 165: 'USB', 206: 'video', 297: 'storage', 332: 'graphics', 336: 'graphics power', 619: 'Bluetooth', 778: 'power chips', 888: 'touch'}
KINDS = {'t': 'threads that an interrupt made run', 'c': 'functions that timers called', 'd': "functions of drivers' timers"}
PLACES = ['block', 'cluster of the small', 'cluster of the large'] + [f'core {c}' for c in range(8)]

def looks(text):
    """[(seconds, depth text, {line: times}, {(kind, name): times})], one for every AT ... END; the other lines."""
    out, rest, now = [], [], None
    for l in text.splitlines():
        if l.startswith('AT '):
            _, when, depth = l.split(' ', 2)
            now = [int(when), depth, {}, {}]
        elif l == 'END' and now: out.append(tuple(now)); now = None
        elif now and l.startswith('WOKE '): now[2].update((int(a), int(b)) for a, b in re.findall(r' (\d+):(\d+)', l))
        elif now and (m := re.match(r'([tcd]) (\d+) (.*)$', l)): now[3][m[1], m[3]] = now[3].get((m[1], m[3]), 0) + int(m[2])
        elif not now: rest.append(l)
    return out, rest

def names(path, text):
    """address -> function, from the symbols of the kernel that runs. In the image the kernel's code lies elsewhere than in its own file: the shift is whole pages, and it is the
    one that puts most of the addresses in TEXT at the start of a function. What does not hit one is in an extension of Apple's."""
    start = {}
    for l in subprocess.run(['nm', path], capture_output=True, text=True).stdout.splitlines():
        if re.match(r'[0-9a-f]{16} [tTsS] ', l): start.setdefault(int(l[:16], 16), l[19:])
    asked = {int(a, 16) for a in re.findall(r'\+([0-9a-f]{12,})', text)}
    shifts = collections.Counter(a - b for a in asked for b in start if not (a - b) & 0xfff)
    shift, hits = shifts.most_common(1)[0] if shifts else (0, 0)
    sure, begins = hits * 2 > len(asked), sorted(start)
    top = begins[-1] + 0x10000 if begins else 0
    # A place inside of a function (@, where a call comes back to) belongs to the last start before it.
    home = {a: a - shift for a in asked if sure and a - shift in start}
    for a in {int(a, 16) for a in re.findall(r'@([0-9a-f]{12,})', text)}:
        at = bisect.bisect_right(begins, a - shift) - 1
        if sure and at >= 0 and a - shift < top: home[a] = begins[at]
    known = sorted(home)
    good = subprocess.run(['c++filt'], input='\n'.join(start[home[a]] for a in known), capture_output=True, text=True).stdout.splitlines() if known else []
    plain = {a: re.sub(r'\(.*', '', g.replace('(anonymous namespace)::', '')) for a, g in zip(known, good)}
    # Many drivers have a run(), a worker(), a timer(): the nearest function with a full name tells whose it is.
    for a, g in zip(known, good):
        if g.startswith('(anonymous namespace)::') and '::' not in plain[a]:
            at = begins.index(home[a])
            near = [start[b] for i in range(1, 25) for b in begins[max(0, at - i):at - i + 1] + begins[at + i:at + i + 1] if re.match(r'_(?!_)', start[b])]
            if near: plain[a] += f' (near {near[0][1:]})'
    return lambda address: plain.get(address, hex(address))

SCHEDULER = re.compile(r'^_?(thread_block\w*|thread_invoke|thread_continue|[Cc]all_continuation|lck_\w+|_?sleep\w*|msleep\w*|IOLockSleep\w*|IORecursiveLockSleep\w*|IOSleep\w*|delay_for_interval|semaphore_\w+|wait_queue\w*|assert_wait\w*|clock_delay\w*|_thread_startup|thread_startup|Switch_context|machine_\w+)$')
def place(text, name):
    """'@a@b@c', the innermost first: what a thread without a name waits in, without the scheduler's own functions"""
    calls = [name(int(a, 16)) for a in re.findall(r'@([0-9a-f]+)', text)]
    own = [c for c in calls if not SCHEDULER.match(c)]
    return 'waits in ' + ' < '.join((own or calls)[:3])

def rested(depth): return [(int(a), int(b)) for a, b in re.findall(r'(\d+) \((\d+) ms\)', depth.split('table:')[1])] if 'table: ss3' in depth else []

def report(text, name):
    out, rest = looks(text)
    say = [l for l in rest if l.strip()]
    if len(out) < 2: return say + ['fewer than two looks']
    a, b = out[0], out[-1]
    s = max(1, b[0] - a[0])
    x, y = rested(a[1]), rested(b[1])
    if x and y:
        say += [f'{p:21s} rested {(q[1] - o[1]) / 10 / s:5.1f} % of {s} s, {(q[0] - o[0]) / s:6.1f} times a second' for p, o, q in zip(PLACES, x, y)]
        say.append(f'all cores together: {sum(q[0] - o[0] for o, q in list(zip(x, y))[3:]) / s:.0f} wake-ups a second')
    else: say.append(f'no table: {b[1]}')
    more = sorted(((n - a[2].get(l, 0), l) for l, n in b[2].items()), reverse=True)
    if more: say.append('what ended the waits, times a second: ' + ', '.join(f"{LINES.get(l, f'core to core ({l})' if l < 16 else f'line {l}')} {n / s:.1f}" for n, l in more if n / s >= 0.2))
    for kind, title in KINDS.items():
        sums = {}
        for (k, n), times in b[3].items():
            if k != kind or times <= a[3].get((k, n), 0): continue
            n2 = re.sub(r'(?:@[0-9a-f]+)+$', lambda m: place(m[0], name), re.sub(r'(?:function )?\+([0-9a-f]+)', lambda m: name(int(m[1], 16)), n))
            sums[n2] = sums.get(n2, 0) + times - a[3].get((k, n), 0)
        if sums: say += [f'{title}, times a second:'] + [f'  {t / s:6.1f}  {n}' for n, t in sorted(sums.items(), key=lambda i: -i[1])[:16] if t / s >= 0.2]
    return say

if __name__ == '__main__':
    said = sys.stdin.read()
    print('\n'.join(report(said, names(sys.argv[1], said) if len(sys.argv) > 1 else lambda a: f'+{a:x}')))

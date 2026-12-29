"""record.py FILE [FROM TO]: record.sh's readings as a table, seconds after the start"""
import re, sys
def read(t):
    s = {k: v for k, v in re.findall(r'#(ps|gpu|bat|up)\n(.*?)(?=#ps\n|#gpu\n|#bat\n|#up\n|\Z)', t, re.S)}
    if len(s) < 4: return None
    cpu = {}
    for l in s['ps'].splitlines():
        m = re.match(r'\s*(\d+)\s+(?:(\d+)-)?(?:(\d+):)?(\d+):([\d.]+)\s+(.*)', l)
        if m: cpu[m[1]] = (int(m[2] or 0) * 86400 + int(m[3] or 0) * 3600 + int(m[4]) * 60 + float(m[5]), m[6].rsplit('/', 1)[-1])
    gpu = {m[1]: (int(m[2]), m[4]) for m in re.finditer(r'^(\d+) (\d+) (\d+) \d+ \d+ (.*)$', s['gpu'], re.M)}
    bat = dict(re.findall(r'"(\w+)" = (\S+)', s['bat'])); amps = int(bat.get('InstantAmperage', 0)); amps -= 1 << 64 if amps >= 1 << 63 else 0
    boot = int(re.search(r'sec = (\d+)', s['up'])[1]); now = int(re.search(r'^(\d{10})$', s['up'], re.M)[1])
    speed = re.search(r'CPU_Speed_Limit\s*=\s*(\d+)', s['up'])
    return now - boot, cpu, gpu, int(re.search(r'at (\d+) ms', s['gpu'])[1]), int(bat['Temperature']) / 100, amps, int(bat['Voltage']) / 1000, bat.get('ExternalConnected'), bat.get('CurrentCapacity'), speed and speed[1]
rows = [r for r in map(read, open(sys.argv[1], errors='replace').read().split('#####\n')) if r]
lo, hi = (float(x) for x in sys.argv[2:4]) if len(sys.argv) > 3 else (0, 1e9)
print('    s  batt C    mA  watt plug  %  limit  cpu%  gpu%  busiest processors | graphics')
for a, b in zip(rows, rows[1:]):
    if not lo <= b[0] <= hi: continue
    t = (b[3] - a[3]) / 1000 or 15
    c = sorted(((v - a[1].get(p, (0,))[0], n) for p, (v, n) in b[1].items()), reverse=True); g = sorted(((v - a[2].get(p, (0,))[0], n) for p, (v, n) in b[2].items()), reverse=True)
    short = lambda n: n.replace('Google Chrome Helper', 'Chrome').replace('Google Chrome He', 'Chrome')[:22]
    print(f'{b[0]:5d}  {b[4]:5.1f} {b[5]:6d} {b[5] * b[6] / 1000:5.1f} {b[7]:>4} {b[8]:>3} {b[9]:>4} {100 * sum(max(x[0], 0) for x in c) / t:6.0f}{sum(max(x[0], 0) for x in g) / t / 10:6.0f}   ' + ', '.join(f'{short(n)} {100 * v / t:.0f}' for v, n in c[:3]) + ' | ' + ', '.join(f'{short(n)} {v / t / 10:.0f}' for v, n in g[:2]))

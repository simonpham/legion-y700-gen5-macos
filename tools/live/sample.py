"""sample.py SECONDS LABEL < two readings: the difference between them, see sample.sh"""
import re, sys
secs, label = float(sys.argv[1]), sys.argv[2]
def read(text):
    part = {k: v for k, v in re.findall(r'#(ps|gpu|bat|up)\n(.*?)(?=#ps\n|#gpu\n|#bat\n|#up\n|\Z)', text, re.S)}
    cpu = {}
    for l in part['ps'].splitlines():
        m = re.match(r'\s*(\d+)\s+(?:(\d+)-)?(?:(\d+):)?(\d+):([\d.]+)\s+(.*)', l)
        if m: cpu[int(m[1])] = (int(m[2] or 0) * 86400 + int(m[3] or 0) * 3600 + int(m[4]) * 60 + float(m[5]), m[6].rsplit('/', 1)[-1])
    gpu = {}
    for l in part['gpu'].splitlines():
        m = re.match(r'(\d+) (\d+) (\d+) (\d+) (\d+) (.*)', l)
        if m: gpu[int(m[1])] = (int(m[2]), int(m[3]), m[6])
    at = re.search(r'at (\d+) ms', part['gpu'])
    bat = dict(re.findall(r'"(\w+)" = (\S+)', part['bat']))
    boot = int(re.search(r'sec = (\d+)', part['up'])[1]); now = int(re.findall(r'^(\d{10})$', part['up'], re.M)[0])
    return cpu, gpu, int(at[1]) if at else 0, bat, now - boot
a, b = map(read, sys.stdin.read().split('#####\n'))
took = (b[2] - a[2]) / 1000 or secs
cpu = sorted(((t - a[0].get(p, (0,))[0], n) for p, (t, n) in b[0].items()), reverse=True)
gpu = sorted(((v[0] - a[1].get(p, (0, 0))[0], v[1] - a[1].get(p, (0, 0))[1], v[2]) for p, v in b[1].items()), reverse=True)
amps = int(b[3].get('InstantAmperage', 0)); amps -= 1 << 64 if amps >= 1 << 63 else 0
print(f"== {label}: {a[4]} to {b[4]} s after the start; battery {int(a[3]['Temperature'])/100:.1f} -> {int(b[3]['Temperature'])/100:.1f} C, {amps} mA at {int(b[3]['Voltage'])/1000:.2f} V")
print(f"   processors {100 * sum(max(c[0], 0) for c in cpu) / took:.0f} % of one core: " + ', '.join(f'{n[:44]} {100 * c / took:.0f}' for c, n in cpu[:8] if c / took > 0.01))
print(f"   graphics {100 * sum(max(g[0], 0) for g in gpu) / took / 1000:.0f} %: " + ', '.join(f'{n[:24]} {100 * g / took / 1000:.0f} ({j / took:.0f} jobs/s)' for g, j, n in gpu[:5] if g > 0))

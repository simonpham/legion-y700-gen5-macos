#!/usr/bin/env python3
"""tools/gpu-values.py: our start-up values of the GPU (IcelandA840HwInit.h, IcelandA840Nonctxt) beside those of Linux and of Qualcomm's own driver, as they
are today. Reads the two public repositories with gh; prints what differs. Ours has more than Qualcomm's where Linux has."""
import pathlib, re, subprocess
HERE = pathlib.Path(__file__).resolve().parent.parent
PIPES = {'PIPE_NONE': 0, 'PIPE_BR': 1, 'PIPE_BV': 2, 'PIPE_LPAC': 3, 'PIPE_AQE0': 4, 'PIPE_AQE1': 5, 'PIPE_DDE_BR': 6, 'PIPE_DDE_BV': 7}
def get(repo, path):
    return subprocess.run(['gh', 'api', f'repos/{repo}/contents/{path}', '-H', 'Accept: application/vnd.github.raw'], check=True, capture_output=True, text=True).stdout
def bits(text):
    return sum(1 << (PIPES[b] if b in PIPES else int(b)) for b in re.findall(r'BIT\((\w+)\)', text)) if 'BIT' in text else int(text.rstrip('uUlL'), 16)
def table(text, start, prefix):
    a = text.index(start); body = re.sub(r'/\*.*?\*/', '', text[a:text.index('\n};', a)], flags=re.S)
    return {m[1]: (bits(m[2]), bits(m[3])) for m in re.finditer(r'\{\s*' + prefix + r'(\w+)\s*,\s*([^,{}]+?)\s*,\s*([^{}]*?)\s*,?\s*\}', body)}
ours = {}
for m in re.finditer(r'\{(0x[0-9a-f]+),\s*(0x[0-9a-f]+),\s*(0x[0-9a-f]+)\},?\s*/\*\s*A\dXX_(\w+)',
                     (HERE / 'src/UniXNU-baldur/package/adreno840/IcelandA840HwInit.h').read_text().split('IcelandA840Nonctxt[][3]')[1].split('};')[0]):
    ours[m[4]] = (int(m[2], 16), int(m[3], 16))
linux = {re.sub(r'^A\dXX_', '', k): v for k, v in table(get('torvalds/linux', 'drivers/gpu/drm/msm/adreno/a8xx_catalog.c'), 'a840_nonctxt_regs[] = {', 'REG_').items()}
vendor = table(get('qualcomm-linux/kgsl', 'adreno-gpulist.h'), 'gen8_2_0_nonctxt_regs[] = {', 'GEN8_')
show = lambda v: 'nothing      ' if v is None else '%08x/%02x  ' % v
print(f'{len(ours)} values of ours, {len(linux)} of Linux, {len(vendor)} of Qualcomm (value/units)')
for name in sorted(set(ours) | set(linux)):
    if ours.get(name) != linux.get(name): print(f'{name:40} ours {show(ours.get(name))} Linux {show(linux.get(name))}')
print('beside Qualcomm\'s, by value and units:')
rest = list(vendor.values())
for name, v in sorted(ours.items()):
    if v in rest: rest.remove(v)
    else: print(f'{name:40} ours {show(v)} not there')
for v in rest: print(f'{"":40} Qualcomm only {show(v)}', [k for k, w in vendor.items() if w == v])

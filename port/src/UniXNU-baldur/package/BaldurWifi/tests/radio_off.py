# SPDX-License-Identifier: BSD-2-Clause-Patent
"""radio_off.py MODULE OUT: ath12k with the patches of ath12k/ (tests/radio_off.c, monitor_reports.c, data_rate.c, monitor_memory.c, later_packets.c, large_packet.c, linux_fixes_mac.c), from a copy of the module that is prepared like a build's.
Neither the checkout nor its out/ is written to."""
import importlib.util
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

module, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
here = Path(__file__).resolve().parent
patches = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else here.parent / 'ath12k'
spec = importlib.util.spec_from_file_location('build', here.parents[2] / 'scripts/build-baldur-wifi.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

stage = out / 'module'
if not stage.is_dir():
    subprocess.run(['git', 'clone', '-q', '--shared', str(module), str(stage)], check=True, stderr=subprocess.DEVNULL)
    subprocess.run(['git', '-C', str(stage), 'checkout', '-q', '--detach', build.ATH12K_COMMIT], check=True)
    (stage / 'deps').symlink_to(module / 'deps')
build.prepare_core(stage, patches)

tree = stage / 'out/ath12k-src'
# New channel rules wait for an idle scan engine (0015): every way there must call for them.
if sum(p.read_text().count('scan.state = ATH12K_SCAN_IDLE') for p in tree.rglob('*.c')) != 1:
    sys.exit('FAILED: a scan ends without ath12k_mac_scan_idle()')
flags = ['-std=gnu11', '-w', '-g', '-O1', '-fsanitize=address', '-DCONFIG_ATH12K_DEBUG', '-include', 'lx_pci.h']
for path in ('shim/include', 'include', 'out/pinned', 'out/ath12k-src', 'out/ath12k-src/wifi7'):
    flags += ['-I', str(stage / path)]


def compile_one(item):
    name, what = item
    return subprocess.run(['clang', *flags, '-c', *map(str, what), '-o', str(out / f'{name}.o')], text=True, capture_output=True)


def names(kind, objects):
    lines = subprocess.run(['nm', '-g', kind, *objects], text=True, capture_output=True, check=True).stdout.split('\n')
    return {line.split()[-1] for line in lines if line and not line.endswith(':')}


def run(program, jobs):
    with ThreadPoolExecutor() as pool:
        for result in pool.map(compile_one, jobs.items()):
            if result.returncode:
                sys.exit(result.stderr[-3000:])
    objects, binary = [str(out / f'{name}.o') for name in jobs], str(out / program)
    # What the test must not reach says its name.
    libc = subprocess.run(['clang', '-fsanitize=address', *objects, '-o', binary], text=True, capture_output=True).stderr
    missing = sorted(n for n in names('-u', objects) - names('-U', objects) if f'"{n}"' in libc)
    stubs = out / f'{program}_stubs.c'
    stubs.write_text('#include <stdio.h>\n#include <stdlib.h>\n' + ''.join(
        f'int stub_{i}(void) __asm__("{n}"); int stub_{i}(void) {{ puts("FAILED: {n[1:]} called"); exit(1); }}\n' for i, n in enumerate(missing)))
    subprocess.run(['clang', '-w', '-fsanitize=address', *objects, str(stubs), '-o', binary], check=True)
    return subprocess.run([binary], env={'ASAN_OPTIONS': 'detect_leaks=0'}).returncode


test = here / 'radio_off.c'
failed = run('radio_off', {
    'test': [test], 'reg': [tree / 'reg.c'], 'rt': [stage / 'shim/src/lx_rt.c'],
    # its own "send the channels" goes by another name: the test is the firmware
    'services': ['-DSERVICES', '-Dath12k_wmi_send_scan_chan_list_cmd=the_real_one', test]})
failed |= run('monitor_reports', {
    'reports': [here / 'monitor_reports.c'], 'hal': [tree / 'hal.c'], 'hal_a': [tree / 'wifi7/hal_qcc2072.c'], 'hal_b': [tree / 'wifi7/hal_wcn7850.c']})
failed |= run('data_rate', {'rate': [here / 'data_rate.c'], 'rt': [stage / 'shim/src/lx_rt.c']})
failed |= run('monitor_memory', {
    'memory': [here / 'monitor_memory.c'], 'hal_f': [tree / 'wifi7/hal_qcc2072.c'], 'hal_g': [tree / 'wifi7/hal_wcn7850.c'],
    # the ring is the test's: hal.c keeps its own under another name
    'hal_e': [*(f'-Dath12k_hal_srng_{n}=the_real_{n}' for n in ('access_begin', 'access_end', 'src_peek', 'src_get_next_entry')), tree / 'hal.c']})
failed |= run('later_packets', {'later': [here / 'later_packets.c']})
failed |= run('large_packet', {'packet': [here / 'large_packet.c'], 'hal_c': [tree / 'wifi7/hal_qcc2072.c'], 'hal_d': [tree / 'wifi7/hal_wcn7850.c']})
failed |= run('linux_fixes_mac', {'mac': [here / 'linux_fixes_mac.c'], 'rt': [stage / 'shim/src/lx_rt.c']})
sys.exit(failed)

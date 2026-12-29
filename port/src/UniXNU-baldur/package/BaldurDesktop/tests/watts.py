# SPDX-License-Identifier: BSD-2-Clause-Patent
"""tools/watts.py reads the kernel's own lines, also where another program's line runs into them."""
import importlib.util
from pathlib import Path

spec = importlib.util.spec_from_file_location('watts', Path(__file__).resolve().parents[5] / 'tools/watts.py')
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)


def load(at, mw, pictures, floors=1):
    return (f'[{at:12.6f}]: BALDUR Load: 60 s by the work, idle level 1: levels 10.6/27 and 7.2/26 on average, cluster 1 at its limit 9% of the time, busiest core '
            f'169 and 144 per mille, now 53.9 and 53.6 C, on average 61 and 61, the tablet takes {mw} mW, 378 changes, boost 0 in 0 looks, floors {floors}, '
            f'a finger in 23% of the looks, pictures in {pictures}%\n')


gpu = ('[  150.000000]: Sandbox apply: x[1]<bytes>[iceland-gpu] live L5(342MHz) bw=3 busy=17% cap=L5(342MHz) g=53.6C c=54.8C b=44.7C, since the last line 707 MHz on '
       'average, 0% at 902 and up, memory asked for 8170 MB/s on average, floors 1\n')
rows = tool.minutes(load(60, 9000, 90) + load(180, 8000, 80) + gpu + load(240, 6000, 90) + load(300, 7000, 70) + load(360, 3000, 2) + load(420, 5000, 30)
                    + '[  430.0]: BALDUR Modes: macOS sets timing 1001: done, frame clock 120 Hz\n[  431.0]: BALDUR Wifi: [6] vdev 0 power save on\n' + load(480, 5500, 95))
assert rows[2]['memory'] == 8.17 and rows[1]['memory'] is None
assert [r['mhz'] for r in rows] == [None, None, 707, 707, 707, 707, 707] and rows[0]['core'] == 16 and rows[-1]['hz'] == 120
found = tool.averages(rows)
assert found[('moving', 'cpu floors 1, gpu floors 1, 165 Hz, Wi-Fi awake')] == (6.5, 6.0, 7.0, 2)
assert found[('moving', 'cpu floors 1, gpu floors 1, 120 Hz, Wi-Fi sleeps')][0] == 5.5
assert found[('moving', 'cpu floors 1, gpu floors 0, 165 Hz, Wi-Fi awake')][3] == 1          # the first minute after the start does not count
assert found[('still', 'cpu floors 1, gpu floors 1, 165 Hz, Wi-Fi awake')][0] == 3.0 and len(found) == 4
print('ok')

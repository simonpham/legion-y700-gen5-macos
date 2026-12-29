# SPDX-License-Identifier: BSD-2-Clause-Patent
"""tools/gpu-programs.py reads what GpuUse.h writes."""
import importlib.util
from pathlib import Path

at = Path(__file__).resolve().parents[5] / 'tools/gpu-programs.py'
spec = importlib.util.spec_from_file_location('gpu_programs', at)
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

head = ': pid ms jobs over-16-ms longest-ms name\n'
first = tool.read('at 10000 ms' + head + '178 1000 500 2 30 WindowServer\n0 100 400 0 1 kernel, turning pictures\n')
later = tool.read('at 20000 ms' + head + '1507 7000 90 80 400 Google Chrome Helper (Aperitif)\n178 2000 1100 2 30 WindowServer\n'
                  '0 100 400 0 1 kernel, turning pictures\n-1 50 3 0 9 all others\n')
span, rows = tool.between(first, later)
assert span == 10000 and rows[178, 'WindowServer'] == [1000, 600, 0, 30] and rows[1507, 'Google Chrome Helper (Aperitif)'] == [7000, 90, 80, 400]
lines = tool.table(span, rows).split('\n')
assert lines[0] == '10 s, GPU busy 80%' and lines[2].split() == ['70.0%', '90', '80', '400', 'ms', 'Google', 'Chrome', 'Helper', '(Aperitif)', '(1507)']
assert lines[-1].endswith('all others') and len(lines) == 5          # the kernel turned nothing in between: no line
print('ok')

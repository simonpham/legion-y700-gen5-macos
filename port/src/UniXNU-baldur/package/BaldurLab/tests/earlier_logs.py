#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""earlier_logs.py make DIR SCRIPTS | check DIR: six runs' logs as BootLog.c prev_log_copy hands them on, and what the tool made of them (tests/run.sh)."""
import struct, sys
from pathlib import Path

w = Path(sys.argv[2])
text = lambda n: ''.join(f'[ {i}.0]: run {n} line {i}\n' for i in range(4000))
if sys.argv[1] == 'make':
    sys.path.insert(0, sys.argv[3])
    log = __import__('read-sheng-log')
    for n in range(1, 7):
        window, message = bytearray(8192 * 4096), text(n).encode()
        fields = dict.fromkeys(log.FIELDS, 0) | dict(magic=b'SHLOG001', version=1, boot_id=n * 0x1000, window_blocks=8192, msg_first=1, msg_blocks=256,
                      msg_bytes=len(message), slot_first=257, slot_blocks=16, slot_count=495, slots_written=1, tag=f'run{n}'.encode())
        log.HEADER.pack_into(window, 0, *(fields[k] for k in log.FIELDS))
        window[4096:4096 + len(message)] = message
        window[257 * 4096:257 * 4096 + 6] = b'slot 0'
        head = struct.pack('<8s4I4I', b'SHPREV01', 1, 2, 8192, 0, 0, 257, 257, 16)
        (w / f'copy-{n}.bin').write_bytes(head.ljust(4096, b'\0') + window[:273 * 4096])
else:
    runs = sorted(p.name for p in (w / 'logs/m3-log8').iterdir())
    assert runs == ['run3-3000', 'run5-5000', 'run6-6000'], runs    # 1 and 2 are gone, 4 was there
    for n in (3, 5, 6):
        assert (w / f'logs/m3-log8/run{n}-{n}000/msgbuf.txt').read_text() == text(n)
    print('three logs came back whole, the known one was left out')

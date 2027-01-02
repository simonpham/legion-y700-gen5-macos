#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Fetch the logs of macOS's last runs, which a later start has overwritten in the log window (package/BaldurLab/LogShelf.h). Android must be running.
usage: pull-earlier-logs.py OUT_DIR [--file REGION_BIN]   -> OUT_DIR/<tag>-<boot>/ as tools/pull-log.sh writes them (private)
A run whose log is already somewhere in OUT_DIR's parent folder is left out."""
import os, struct, subprocess, sys
from pathlib import Path

LAB = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(LAB / 'src/UniXNU-sheng/scripts'))
BLOCK, SHELVES, SHELF = 4096, 4, 1344                           # LogShelf.h
sys.path.insert(0, str(LAB / 'tools'))
PLACES = __import__('places').here()
BASE, REGION = PLACES['export'], 65536                          # the export region of the pinned file
FIRST = (REGION - SHELVES * SHELF) * BLOCK

def region(offset, size, dump):
    if dump is not None:
        return dump[offset:offset + size]
    p = '/data/local/tmp'
    data = subprocess.run(['adb', 'exec-out', f"su -c '{p}/pinfile readat {PLACES['file']} /dev/block/by-name/userdata {BASE + offset} {size} 2>/dev/null'"],
                          stdin=subprocess.DEVNULL, capture_output=True, check=True).stdout
    if len(data) != size:
        sys.exit(f'short read at {offset}: {len(data)} of {size} bytes: {data[:200]!r}')
    return data

def main():
    log = __import__('read-sheng-log')
    out = Path(sys.argv[1]).resolve()
    dump = Path(sys.argv[3]).read_bytes() if sys.argv[2:3] == ['--file'] else None
    os.umask(0o077)
    there = []
    for shelf in range(SHELVES):
        magic, number, size = struct.unpack_from('<8s2I', region(FIRST + shelf * SHELF * BLOCK, BLOCK, dump))
        if magic == b'BDOLD001' and 0 < size <= (SHELF - 1) * BLOCK:
            there.append((number, shelf, size))
    for number, shelf, size in sorted(there):
        window = log.prev_window(region(FIRST + (shelf * SHELF + 1) * BLOCK, -(-size // BLOCK) * BLOCK, dump)[:size])
        head = log.header(window)
        run = f"{head['tag'].split(bytes(1))[0].decode(errors='replace') or 'untagged'}-{head['boot_id']:x}"
        known = next((d for d in out.parent.glob(f'*/{run}')), None)
        if known:
            print(f'log {number}: {run} is already in {known.parent.name}')
            continue
        out.mkdir(parents=True, exist_ok=True)
        log.decode(window, out)
        print(f'log {number}: {run}, {size} bytes')
    if not there:
        print('no earlier logs on the shelves')

main()

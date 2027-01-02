#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""pinned-tablet-test.py: pinfile and storemove on the tablet itself, with two small files of their own (40 and 170 MiB) that are deleted again. Before new-disk.sh moves a
real volume. Android must run; no macOS file is read or written. What a Mac cannot show: that the file system pins such files, where it puts them, and that what
goes past it onto the flash comes back the same."""
import hashlib
import os
import random
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
T = os.environ.get('BALDUR_TABLET_DIR', '/data/local/tmp') + '/pinned-test'
FLASH = os.environ.get('BALDUR_FLASH', '/dev/block/by-name/userdata')
BLOCK, MIB = 4096, 1 << 20
OLD, NEW = 9000, 33000                                                  # pages of the two volumes: a bitmap of one block, and one of two
FRONT = 2 * MIB                                                         # where the stores begin in their files
bad = 0


def adb(*words, give=None):
    return subprocess.run(['adb', *words], input=give, capture_output=True, timeout=120, stdin=subprocess.DEVNULL if give is None else None,
                          env={**os.environ, 'ADB_LIBUSB': '0'}).stdout


def root(command):
    return adb('shell', f"su -c '{command}'").decode(errors='replace').replace('\r', '')


def need(ok, what, said=''):
    global bad
    print(('ok    ' if ok else 'WRONG ') + what + ('' if ok else f'\n{said}'), flush=True)
    bad += not ok
    return ok


def window(pages):
    return (1 + -(-pages // 32768) + pages) * BLOCK


def header(pages, seed, generation):
    head = b'SHNGDATA' + struct.pack('<IIQ', 1, 64, pages) + seed + struct.pack('<I', generation)
    return (head + struct.pack('<I', zlib.crc32(head))).ljust(BLOCK, b'\0')


def read(name, at, size):
    """Past every cache, from the flash."""
    root('sync; echo 3 > /proc/sys/vm/drop_caches')
    return adb('exec-out', f"su -c '{T}/pinfile readat {T}/{name} {FLASH} {at} {size} 2>/dev/null'")


def test(folder):
    dice = random.Random(11)
    for name, size in (('old.img', 40 * MIB), ('new.img', 170 * MIB)):
        said = root(f'{T}/pinfile create {T}/{name} {size} 2>&1')
        if not need(said.strip() == 'pinned', f'{name}: pinned, {size // MIB} MiB', said):
            return
        pieces = [l.split() for l in root(f'{T}/pinfile extents {T}/{name} 2>/dev/null').splitlines()]
        need(sum(int(p[2]) for p in pieces) == size, f'        in {len(pieces)} pieces', pieces)
    seeds = hashlib.sha256(b'small old').digest(), hashlib.sha256(b'small new').digest()
    have = sorted(set(dice.sample(range(OLD), 1500)) | set(range(2000, 4500)) | {0, OLD - 1})
    bitmap = bytearray(BLOCK)
    for page in have:
        bitmap[page >> 3] |= 1 << (page & 7)
    pages = {page: dice.randbytes(BLOCK) for page in have}
    store = header(OLD, seeds[0], 21) + bytes(bitmap) + b''.join(pages.get(page, b'\xee' * BLOCK) for page in range(OLD))
    (folder / 'store.bin').write_bytes(store)
    adb('push', '-Z', str(folder / 'store.bin'), f'{T}/store.bin')
    root(f'{T}/pinfile writeat {T}/old.img {FLASH} {FRONT} < {T}/store.bin; {T}/pinfile zeroat {T}/new.img {FLASH} {FRONT} {BLOCK}')
    if not need(read('old.img', FRONT, len(store)) == store, f'writeat and readat: {len(store) // MIB} MiB come back from the flash as they were sent'):
        return
    need(read('new.img', FRONT, BLOCK) == bytes(BLOCK), 'zeroat: zeros on the flash')
    move = f'{T}/storemove {FLASH} {T}/old.img {FRONT} {OLD} {seeds[0].hex()} {T}/new.img {FRONT} {NEW} {seeds[1].hex()}'
    said = root(f'{move} 2>&1; echo ended $?')
    need(f'moved: {len(have)} pages' in said and said.strip().endswith('ended 0'), 'storemove: ' + (said.strip().splitlines() or ['nothing'])[-2 if 'ended' in said else -1], said)
    want = [header(NEW, seeds[1], 21), bytes(bitmap), bytes(BLOCK)]
    got = read('new.img', FRONT, window(NEW))
    need(got[:3 * BLOCK] == b''.join(want) and len(got) == window(NEW), 'the new store: header and bitmap')
    need(all(got[(3 + page) * BLOCK:(4 + page) * BLOCK] == data for page, data in pages.items()), f'the new store: all {len(have)} pages')
    need(read('old.img', FRONT, len(store)) == store, 'the old store is as it was')
    said = root(f'{move} 2>&1; echo ended $?')
    need('already' in said and 'ended 1' in said and read('new.img', FRONT, 3 * BLOCK) == b''.join(want), 'a second move is refused', said)
    for seconds in ('0.02', '0.01', '0.005', '0.002'):
        said = root(f'{T}/pinfile zeroat {T}/new.img {FLASH} {FRONT} {BLOCK}; timeout {seconds} {move} > /dev/null 2>&1; {T}/pinfile readat {T}/new.img {FLASH} {FRONT} 8 2>/dev/null')
        if not said.startswith('SHNGDATA'):
            said = root(f'{move} 2>&1; echo ended $?')
            need(f'moved: {len(have)} pages' in said and read('new.img', FRONT, window(NEW)) == got, f'cut off after {seconds} s and started again: the same store', said)
            return
    need(True, 'cut off in the middle: too quick for that')


def main():
    device = next((l.split()[0] for l in adb('devices', '-l').decode().splitlines() if 'model:TB323FU' in l and l.split()[1] == 'device'), None)
    if not device:
        sys.exit('the tablet is not connected')
    os.environ['ANDROID_SERIAL'] = device
    if root('id -u').strip() != '0':
        sys.exit('no root')
    if root(f'ls -d {T} 2>/dev/null').strip():
        sys.exit(f'{T} is there already: look what it is, then delete it')
    root(f'mkdir {T}; chmod 777 {T}')
    try:
        with tempfile.TemporaryDirectory() as made:
            for program in (HERE / 'pinfile', HERE / 'storemove/storemove'):
                adb('push', str(program), f'{T}/{program.name}')
            root(f'chmod 755 {T}/pinfile {T}/storemove')
            test(Path(made))
    finally:
        root(f'rm -f {T}/old.img {T}/new.img {T}/store.bin {T}/pinfile {T}/storemove; rmdir {T}')
    need(not root(f'ls -d {T} 2>/dev/null').strip(), 'both files are gone again')
    sys.exit(bad != 0)


main()

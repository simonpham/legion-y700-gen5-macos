#!/usr/bin/env python3
"""places.py [NAME]: what lies where in the file that holds macOS, in bytes from its start, as the kernel works it out (ShengUfs/NativeUfs.cpp, native_ufs_store_open and native_ufs_log_open):
  file    its path in Android          bytes   its size, from the pieces the kernel's table is made of
  store   the changes to the user's volume: header, bitmap, pages (RamBlock/PersistOverlay.h)    store_bytes   pages
  export  pictures, reports and earlier logs, 256 MiB     log   the kernel's log, the last 32 MiB
The store ends 1 GiB before the end of the file (log-reserve); its size follows from data_gib in board.toml, and the volume's seed must have the same.
Which file: tools/macos-build.sh. Without NAME: all of them.
places.py size SYSTEM_BYTES: how large a file for this macOS has to be (whole GiB): the system's image, then the store, then the last GiB.
places.py gib: the volume's size.   places.py NAME FILE_BYTES: where NAME lies in a file of that size, before there is one."""
import importlib.util
import struct
import sys
import tomllib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import macos_build  # noqa: E402

BLOCK, GIB, LOG, EXPORT = 4096, 1 << 30, 32 << 20, 256 << 20
DISK = macos_build.ROOT / macos_build.DISK


def store_bytes(data_gib):
    pages = data_gib * GIB // BLOCK
    return (1 + -(-pages // (8 * BLOCK)) + pages) * BLOCK


def places(file_blocks, data_gib):
    size, store = file_blocks * BLOCK, store_bytes(data_gib)
    if size < GIB + store:
        raise SystemExit(f'a volume of {data_gib} GiB does not fit into a file of {size} bytes')
    return {'bytes': size, 'store': size - GIB - store, 'store_bytes': store, 'pages': data_gib * GIB // BLOCK, 'export': size - LOG - EXPORT, 'log': size - LOG}


def volume_gib():
    board = tomllib.loads((macos_build.ROOT / 'src/UniXNU-baldur/board.toml').read_text())
    target = macos_build.merge(board['payload'], macos_build.target(board).get('payload', {}))
    if any(w.startswith('log-reserve=') for w in target['kernel_args']):
        raise SystemExit('log-reserve= moves the store: teach tools/places.py about it')
    return target['runtime']['data_gib']


def here():
    for name in ('path', 'extents.txt', 'data-seed.img'):
        if not (DISK / name).is_file():
            raise SystemExit(f'{macos_build.DISK}/{name} is missing: {macos_build.NAME} has no file on the tablet yet (docs/from-zero.md, step 9)')
    spec = importlib.util.spec_from_file_location('extents', macos_build.ROOT / 'src/UniXNU-baldur/tools/pinned-extents-header.py')
    extents = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(extents)
    gib = volume_gib()
    with open(DISK / 'data-seed.img', 'rb') as seed:
        magic, _, logical = struct.unpack('<8s8sQ', seed.read(24))
    if magic != b'DBRDISK1' or logical != gib * GIB:
        raise SystemExit(f'{macos_build.DISK}/data-seed.img is for {logical / GIB:g} GiB, board.toml says data_gib = {gib}')
    return {'file': (DISK / 'path').read_text().strip(), **places(extents.blocks(extents.read(DISK / 'extents.txt')), gib)}


if __name__ == '__main__':
    words = sys.argv[1:]
    if words[:1] == ['size']:
        system = int(words[1])
        print(-(-(-(-system // BLOCK) * BLOCK + store_bytes(volume_gib()) + GIB) // GIB) * GIB)
    elif words == ['gib']:
        print(volume_gib())
    elif len(words) == 2:
        print(places(int(words[1]) // BLOCK, volume_gib())[words[0]])
    else:
        found = here()
        print(found[words[0]] if words else '\n'.join(f'{k} {v}' for k, v in found.items()))

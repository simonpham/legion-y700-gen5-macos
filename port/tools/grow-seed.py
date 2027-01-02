#!/usr/bin/env python3
"""grow-seed.py OLD.img [NEW.img GIB]: the same seed of the user's volume (data-seed.img, format DBRDISK1) for a larger disk.

Every byte stays where it is; only the disk's size in the header changes. That is the point: what macOS has written lies in the store as single pages, and
everything else is read from the seed, so a store belongs to one seed for good. A seed made anew would have another file system and make the store worthless.
macOS sees a larger disk with a smaller volume on it; `diskutil apfs resizeContainer diskN 0` then takes the new room, in use and with all files.

Prints size in pages and sum of both, as tools/storemove takes them; without NEW.img those of OLD.img."""
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src/UniXNU/drivers/DarwinBoot/Test'))
import packed_ramdisk  # noqa: E402


def grow(blob, gib):
    old, extents = packed_ramdisk.regions(blob)
    new = gib << 30
    if not old < new <= packed_ramdisk.MAX_LOGICAL:
        raise SystemExit(f'the seed is for {old >> 30} GiB; the new size must be larger, at most {packed_ramdisk.MAX_LOGICAL >> 30} GiB')
    grown = blob[:16] + struct.pack('<Q', new) + blob[24:]
    size, same = packed_ramdisk.regions(grown)
    assert size == new and len(same) == len(extents) and all(a[0] == b[0] and a[1] == b[1] for a, b in zip(extents, same))
    return grown


def identity(blob):
    size, extents = packed_ramdisk.regions(blob)
    return f'pages {size // packed_ramdisk.PAGE} sum {packed_ramdisk.logical_hash(size, extents)}'


if __name__ == '__main__':
    if len(sys.argv) == 2 and Path(sys.argv[1]).is_file():
        print(identity(Path(sys.argv[1]).read_bytes()))
        sys.exit()
    if len(sys.argv) != 4 or not sys.argv[3].isdigit():
        raise SystemExit(__doc__)
    source, target = Path(sys.argv[1]), Path(sys.argv[2])
    if target.exists():
        raise SystemExit(f'{target} exists')
    blob = source.read_bytes()
    grown = grow(blob, int(sys.argv[3]))
    target.write_bytes(grown)
    print('old', identity(blob)); print('new', identity(grown))

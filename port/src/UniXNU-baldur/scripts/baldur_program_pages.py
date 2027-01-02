# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Every program and library that goes into an image begins its segments on pages of 16 KiB, as on every Mac. Since kernel patch 0153 programs have such pages,
and macOS refuses a program laid out for 4 KiB: launchd then tries it again for ever, and nothing else says so (games38: no Y700.app, no on-screen keyboard,
no hardware decoding). usage: baldur_program_pages.py FILE_OR_FOLDER..."""
import struct
import sys
from pathlib import Path

PAGE = 0x4000
LC_SEGMENT_64, MH_OBJECT = 0x19, 1                            # an object file is not linked yet: it has no pages


def slices(data):
    """The 64-bit Mach-O images in a file, each with its offset. Nothing for any other file."""
    if data[:4] == b'\xcf\xfa\xed\xfe':
        yield 0
    elif data[:4] in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf') and len(data) >= 8:
        count, wide = struct.unpack_from('>I', data, 4)[0], data[3] == 0xbf
        size = 32 if wide else 20
        if count > 32 or 8 + count * size > len(data):        # a Java class begins with the same four bytes
            return
        for i in range(count):
            offset = struct.unpack_from('>Q' if wide else '>I', data, 8 + i * size + 8)[0]
            if data[offset:offset + 4] == b'\xcf\xfa\xed\xfe':
                yield offset


def wrong(path):
    """The segments of a file that do not begin on a page, in memory or in the file."""
    data, found = Path(path).read_bytes(), []
    for base in slices(data):
        kind, count, at = *struct.unpack_from('<II', data, base + 12), base + 32
        if kind == MH_OBJECT:
            continue
        for _ in range(count):
            command, size = struct.unpack_from('<II', data, at)
            if command == LC_SEGMENT_64:
                name = data[at + 8:at + 24].rstrip(b'\0').decode()
                address, length, offset, stored = struct.unpack_from('<QQQQ', data, at + 24)
                if length and (address % PAGE or (stored and offset % PAGE)):
                    found.append(f'{name} at {address:#x}, {offset:#x} in the file')
            at += size
    return found


def check(*places):
    """All files in these folders (or these files). Ends the build at the first look that finds one."""
    bad, programs = [], 0
    for place in map(Path, places):
        for path in sorted(place.rglob('*')) if place.is_dir() else [place]:
            if path.is_symlink() or not path.is_file():
                continue
            programs += any(True for _ in slices(path.read_bytes()))
            bad += [f'{path}: {segment}' for segment in wrong(path)]
    if bad:
        raise SystemExit('not laid out for pages of 16 KiB, macOS would not start it:\n  ' + '\n  '.join(bad))
    return programs


if __name__ == '__main__':
    print(check(*sys.argv[1:]), 'programs and libraries, all on pages of 16 KiB')

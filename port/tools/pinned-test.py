#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""pinned-test.py: the two programs that write past Android onto its flash, tools/pinfile and tools/storemove, on a pretended flash (pinned-host.h). No tablet.

Two macOS files in pieces, in between everything that belongs to Android. After each command every byte of the flash is compared with what it must be: what
was asked for has changed, and nothing else. Also what must end in an error, and then without a single byte written."""
import concurrent.futures
import hashlib
import os
import random
import re
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
K, BLOCK = 1024, 4096
bad = 0


def need(ok, what):
    global bad
    print(('ok    ' if ok else 'WRONG ') + what)
    bad += not ok


def build(compiler, source, *flags):
    subprocess.run(['xcrun', compiler, *flags, '-DPINNED_HOST', '-O1', '-g', '-Wall', '-Wextra', '-Wno-unused-function', '-fsanitize=address,undefined', '-fno-sanitize-recover=all',
                    str(HERE / source), '-o', Path(source).stem], check=True)
    return Path.cwd() / Path(source).stem


class Flash:
    """The partition, and where the two files lie on it."""
    def __init__(self, folder, blocks, seed):
        self.folder, self.path, self.random = folder, folder / 'flash', random.Random(seed)
        self.data = bytearray(b''.join(self.random.randbytes(BLOCK) for _ in range(blocks)))
        self.free, self.files = list(range(0, blocks, 16)), {}          # Android's share too: pieces are taken from anywhere
        self.random.shuffle(self.free)
        self.path.write_bytes(self.data)

    def file(self, name, blocks):
        pieces, at = [], 0
        while at < blocks:
            start, size = self.free.pop(), self.random.choice([1, 3, 16, 16, 16])
            size = min(size, blocks - at)
            pieces.append((at, start, size))
            at += size
        return self.lay(name, pieces)

    def lay(self, name, pieces):
        self.files[name] = pieces
        (self.folder / name).write_bytes(b'')
        (self.folder / f'{name}.pieces').write_text(''.join(f'{a * BLOCK} {p * BLOCK} {n * BLOCK} 0x00001088\n' for a, p, n in pieces))
        return self.folder / name

    def put(self, name, at, data):
        """What the flash must hold once `data` stands at byte `at` of the file."""
        for a, p, n in self.files[name]:
            a, p, n = a * BLOCK, p * BLOCK, n * BLOCK
            low, high = max(at, a), min(at + len(data), a + n)
            if low < high:
                self.data[p + low - a:p + high - a] = data[low - at:high - at]

    def get(self, name, at, size):
        return b''.join(bytes(self.data[(p - a) * BLOCK + max(at, a * BLOCK):(p - a) * BLOCK + min(at + size, (a + n) * BLOCK)])
                        for a, p, n in self.files[name] if max(at, a * BLOCK) < min(at + size, (a + n) * BLOCK))

    def right(self):
        return self.path.read_bytes() == self.data


def run(program, *words, give=b''):
    r = subprocess.run([str(program), *map(str, words)], input=give, capture_output=True)
    return r.returncode, r.stdout, r.stderr.decode()


def up(data):
    return data + bytes(-len(data) % BLOCK)


def pinfile_tests(folder):
    flash, tool = Flash(folder, 30000, 1), build('clang', 'pinfile.c')
    blocks = 9000                                                       # 35 MB: several of the program's 4 MiB buffers
    name = flash.file('one.img', blocks)
    flash.file('other.img', 500)
    code, text, said = run(tool, 'extents', name)
    lines = [tuple(map(int, l.split()[:3])) for l in text.decode().splitlines()]
    need(code == 0 and lines == [(a * BLOCK, p * BLOCK, n * BLOCK) for a, p, n in flash.files['one.img']] and re.fullmatch(f'total {blocks * BLOCK}\n', said) is not None,
         f'extents: all {len(lines)} pieces and their total')
    flags = {l.split()[3] for l in text.decode().splitlines()[:-1]}
    need(flags == {'0x00001088'}, 'extents: the flags as the file system says them')
    data = flash.random.randbytes(20 * K * K + 5 * K)
    code, _, said = run(tool, 'write', name, flash.path, give=data)
    flash.put('one.img', 0, up(data))
    need(code == 0 and flash.right() and said == f'written {len(data)}\n', 'write: from the start, the last block filled up with zeros')
    for at, size in ((0, BLOCK), (7 * BLOCK, 1), (123 * BLOCK, 9 * K * K + 513), ((blocks - 3) * BLOCK, 3 * BLOCK), ((blocks - 1) * BLOCK, 100), (5 * BLOCK, 0)):
        data = flash.random.randbytes(size)
        code, _, said = run(tool, 'writeat', name, flash.path, at, give=data)
        flash.put('one.img', at, up(data))
        need(code == 0 and flash.right() and said == f'written {size}\n', f'writeat: {size} bytes at {at}')
    for at, size in ((0, 1), (4095, 2), (100 * BLOCK + 7, 12 * K * K), (blocks * BLOCK - 1, 1), (0, blocks * BLOCK), (blocks * BLOCK, 0)):
        code, got, _ = run(tool, 'readat', name, flash.path, at, size)
        need(code == 0 and got == flash.get('one.img', at, size) and len(got) == size, f'readat: {size} bytes at {at}')
    code, got, _ = run(tool, 'read', name, flash.path, 6 * K * K + 3)
    need(code == 0 and got == flash.get('one.img', 0, 6 * K * K + 3), 'read: from the start')
    code, _, said = run(tool, 'zeroat', name, flash.path, 200 * BLOCK, 3000 * BLOCK)
    flash.put('one.img', 200 * BLOCK, bytes(3000 * BLOCK))
    need(code == 0 and flash.right() and said == f'zeroed {3000 * BLOCK}\n', 'zeroat: zeros there and nowhere else')
    end = blocks * BLOCK
    for what, words, give in (
            ('writing beyond the end', ('writeat', name, flash.path, end + BLOCK), b'x'),
            ('writing at an odd place', ('writeat', name, flash.path, 512), b'x'),
            ('zeros beyond the end', ('zeroat', name, flash.path, end - BLOCK, 2 * BLOCK), b''),
            ('zeros of an odd length', ('zeroat', name, flash.path, 0, 100), b''),
            ('reading beyond the end', ('readat', name, flash.path, end, 1), b''),
            ('a number with something behind it', ('writeat', name, flash.path, '4096k'), b'x'),
            ('an empty number', ('writeat', name, flash.path, ''), b'x'),
            ('a negative number', ('zeroat', name, flash.path, '-4096', BLOCK), b''),
            ('a number of 30 digits', ('readat', name, flash.path, '1' * 30, 1), b''),
            ('a file that is not there', ('writeat', folder / 'none.img', flash.path, 0), b'x'),
            ('too few words', ('writeat', name, flash.path), b'x')):
        code, _, said = run(tool, *words, give=give)
        need(code != 0 and said != '' and flash.right(), f'refused, nothing written: {what} ({said.splitlines()[0][:60] if said else "silent"})')
    last = flash.random.randbytes(BLOCK)
    code, _, said = run(tool, 'writeat', name, flash.path, end - BLOCK, give=last + b'more')
    flash.put('one.img', end - BLOCK, last)
    need(code != 0 and flash.right(), 'more input than the file holds: said so, nothing behind the file')
    pieces = folder / 'one.img.pieces'
    kept = pieces.read_text()
    pieces.write_text(kept + f'{end} {len(flash.data)} {BLOCK} 0x00001088\n')
    code, _, _ = run(tool, 'write', name, flash.path, give=b'x' * BLOCK)
    need(code != 0 and flash.right(), 'refused: a piece beyond the end of the flash')
    lines = kept.splitlines()
    pieces.write_text('\n'.join(lines[:4] + lines[5:]) + '\n')
    code, _, _ = run(tool, 'write', name, flash.path, give=b'x' * BLOCK)
    need(code != 0 and flash.right(), 'refused: a file with a hole')


def header(pages, seed, generation):
    head = b'SHNGDATA' + struct.pack('<IIQ', 1, 64, pages) + seed + struct.pack('<I', generation)
    return up(head + struct.pack('<I', zlib.crc32(head)))


def storemove_tests(folder):
    flash = Flash(folder, 70000, 2)
    tool = build('clang++', 'storemove/storemove.cpp', '-std=c++17', f'-I{ROOT}/src/UniXNU/drivers/RamBlock')
    old_pages, new_pages, front = 9000, 33000, 50                       # the larger volume's bitmap has two blocks
    old_seed, new_seed = hashlib.sha256(b'old').digest(), hashlib.sha256(b'new').digest()
    window = lambda pages: 1 + -(-pages // 32768) + pages  # noqa: E731
    old, new = flash.file('old.img', front + window(old_pages) + 30), flash.file('new.img', front + window(new_pages) + 30)
    have = sorted(flash.random.sample(range(old_pages), 2500)) + list(range(old_pages - 3, old_pages))
    have = sorted(set(have) | set(range(1000, 3500)))                   # a long run, over the program's 4 MiB at once
    bitmap = bytearray(BLOCK)
    for page in have:
        bitmap[page >> 3] |= 1 << (page & 7)
    flash.put('old.img', front * BLOCK, header(old_pages, old_seed, 77) + bytes(bitmap))
    flash.path.write_bytes(flash.data)
    words = [flash.path, old, front * BLOCK, old_pages, old_seed.hex(), new, front * BLOCK, new_pages, new_seed.hex()]
    _, taken, size = flash.files['old.img'][9]                          # a third file: as the new one, but one of its pieces is the old one's
    swap = next(i for i, piece in enumerate(flash.files['new.img']) if piece[2] == size)
    mixed = flash.lay('mixed.img', [(a, taken if i == swap else p, n) for i, (a, p, n) in enumerate(flash.files['new.img'])])
    for what, place, value in (('another seed', 4, new_seed.hex()), ('a wrong place of the old store', 2, 0), ('a smaller volume', 7, old_pages - 1),
                               ('the same file twice', 5, old), ('two files with one place in common', 5, mixed), ('a store that ends beyond the file', 6, (front + 60) * BLOCK), ('an odd place', 6, 512),
                               ('a seed that is no sum', 8, 'x' * 64)):
        wrong = list(words)
        wrong[place] = value
        code, text, said = run(tool, *wrong)
        need(code != 0 and flash.right(), f'storemove refuses: {what} ({(text.decode() + said).splitlines()[0][:70]})')
    code, text, said = run(tool, *words)
    for page in have:
        flash.put('new.img', (front + 1 + 2 + page) * BLOCK, flash.get('old.img', (front + 1 + 1 + page) * BLOCK, BLOCK))
    flash.put('new.img', front * BLOCK, header(new_pages, new_seed, 77) + up(bytes(bitmap)) + bytes(BLOCK))
    need(code == 0 and f'moved: {len(have)} pages' in text.decode(), f'storemove: {text.decode().splitlines()[-1] if text else said}')
    need(flash.right(), 'the old file and all of Android as before, in the new file exactly header, bitmap and pages')
    code, text, _ = run(tool, *words)
    need(code != 0 and b'already' in text and flash.right(), 'storemove refuses: a second time, over the volume that is there now')


def part(number):
    with tempfile.TemporaryDirectory() as made:
        os.chdir(made)
        (pinfile_tests, storemove_tests)[number](Path(made).resolve())
    return bad


if __name__ == '__main__':
    with concurrent.futures.ProcessPoolExecutor(2) as pool:
        sys.exit(any(list(pool.map(part, range(2)))))

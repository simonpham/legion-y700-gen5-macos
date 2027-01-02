#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""new-disk-test.py: tools/new-disk.sh from the first look to the moved volume, against a pretended tablet: adb is a script, the flash a sparse file, pinfile and
storemove are the real ones (-DPINNED_HOST). First tools/pinned-tablet-test.py, which is for the tablet itself. Then a volume of 1 GiB becomes one of 3. Then everything that must stop it, and that nothing is written in those cases."""
import hashlib
import os
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OLD, NEW, BLOCK, GIB, MIB = 'macos-27.3-26C5035r', 'macos-27.3.1-26C91', 4096, 1 << 30, 1 << 20
ZEROS = bytes(64 << 10)
bad = 0


def need(ok, what, said=''):
    global bad
    print(('ok    ' if ok else 'WRONG ') + what + ('' if ok else f'\n{said}'))
    bad += not ok


ADB = '''#!/bin/bash
# adb as far as new-disk.sh uses it. su -c '…' is run here, with the tablet's programs in front.
case $1 in
  devices) echo "List of devices attached"; echo "ABC device usb:1 model:TB323FU" ;;
  push) shift; [ "$1" != -Z ] || shift; if [ -e "$FAKE/stall" ]; then rm "$FAKE/stall"; head -c 1000 "$1" > "$2"; else cp "$1" "$2"; fi ;;
  shell|exec-out) c=${2#su -c \\'}; PATH="$FAKE/bin:$PATH" bash -c "${c%\\'}" 2> >(grep -v drop_caches >&2) ;;
  kill-server|start-server|wait-for-device) ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
'''
STAT = '''#!/bin/bash
# the tablet's stat: -c %s FILE, -f -c %a|%S FOLDER
case "$1 $2 $3" in "-c %s "*) [ -e "$3" ] && exec /usr/bin/stat -f %z "$3"; exit 1 ;; "-f -c %a") cat "$FAKE/free" ;; "-f -c %S") echo 4096 ;; esac
'''
PINFILE = '''#!/bin/bash
# the real program; a file that it makes gets its places on the flash, as the file system would choose them
[ "$1" = create ] && { [ ! -e "$2" ] || exit 1; python3 -I "$FAKE/lay.py" "$2" "$3"; }
exec "$FAKE/real-pinfile" "$@"
'''
LAY = '''
import os, sys
path, size, at, lines, G, M = sys.argv[1], int(sys.argv[2]), 0, [], 1 << 30, 1 << 20
if size < G:                                                        # the small trial's two files, one behind the other
    first = (12 + os.path.exists(os.environ["FAKE"] + "/small")) * G
    open(os.environ["FAKE"] + "/small", "w").close()
    places = (first + 600 * M, 3 * M), (first, 20 * M), (first + 100 * M, size)
else:
    places = (30 * G, 3 * M), (20 * G, G), (35 * G, 2 * M), (22 * G, size)      # four pieces, not in the flash's order
for place, n in places:
    n = min(n, size - at)
    lines.append(f"{at} {place} {n} 0x00001088"); at += n
open(path + ".pieces", "w").write("\\n".join(lines) + "\\n")
'''


class Tablet:
    def __init__(self, folder):
        self.port, self.fake = folder / 'port', folder / 'fake'
        self.data = folder / 'data'                                     # /data/local/tmp
        for f in (self.port / 'src/UniXNU-baldur', self.port / 'src/UniXNU/drivers/DarwinBoot', self.fake / 'bin', self.data, self.port / f'local/disks/{OLD}'):
            f.mkdir(parents=True)
        shutil.copytree(ROOT / 'tools', self.port / 'tools', ignore=shutil.ignore_patterns('__pycache__', 'nm-tests', 'gpufind'))
        shutil.copytree(ROOT / 'src/UniXNU-baldur/tools', self.port / 'src/UniXNU-baldur/tools')
        python = self.port / 'venv/bin/python'
        python.parent.mkdir(parents=True)
        python.write_text(f'#!/bin/bash\nexec "{sys.executable}" "$@"\n')
        python.chmod(0o755)
        shutil.copytree(ROOT / 'src/UniXNU/drivers/DarwinBoot/Test', self.port / 'src/UniXNU/drivers/DarwinBoot/Test')
        board = (ROOT / 'src/UniXNU-baldur/board.toml').read_text()
        board = re.sub(r'(?m)^data_gib = \d+$', 'data_gib = 1', board)
        head = f'[os_overrides."{NEW}".payload.runtime]\n'
        assert head in board
        (self.port / 'src/UniXNU-baldur/board.toml').write_text(board.replace(head, head + 'data_gib = 3\n'))
        for name, text in (('bin/stat', STAT), ('bin/pinfile', PINFILE), ('adb', ADB), ('lay.py', LAY), ('bin/id', '#!/bin/bash\necho 0\n'), ('bin/rm', '#!/bin/bash\n/bin/rm "$@"; for f; do /bin/rm -f "$f.pieces"; done\n'),
                          
                           ('bin/sha256sum', '#!/bin/bash\nexec shasum -a 256 "$@"\n')):
            (self.fake / name).write_text(text)
            (self.fake / name).chmod(0o755)
        flags = ['-DPINNED_HOST', '-O2', '-Wno-unused-function']
        both = [subprocess.Popen(['xcrun', 'clang', *flags, str(ROOT / 'tools/pinfile.c'), '-o', str(self.fake / 'real-pinfile')]),
                subprocess.Popen(['xcrun', 'clang++', '-std=c++17', *flags, f'-I{ROOT}/src/UniXNU/drivers/RamBlock', str(ROOT / 'tools/storemove/storemove.cpp'),
                                  '-o', str(self.port / 'tools/storemove/storemove')])]
        assert not any(p.wait() for p in both)
        shutil.copy(self.fake / 'bin/pinfile', self.port / 'tools/pinfile')  # the script sends it over
        self.flash = self.fake / 'flash'
        with open(self.flash, 'wb') as f:
            f.truncate(40 * GIB)
        (self.fake / 'free').write_text(str(60 * GIB // BLOCK))
        self.random = random.Random(3)
        self.old_volume()

    def old_volume(self):
        """3 GiB at 1 GiB of the flash, in two pieces; a seed with two places, a store with 700 pages of changes."""
        size, first = 3 * GIB, GIB + 4 * MIB
        self.old_file = self.data / 'macos-root.img'
        self.old_file.write_bytes(b'')
        lines = f'0 {2 * GIB} {first} 0x00001088\n{first} {8 * GIB} {size - first} 0x00001089\n'
        Path(f'{self.old_file}.pieces').write_text(lines)
        disk = self.port / f'local/disks/{OLD}'
        (disk / 'extents.txt').write_text(lines)
        (disk / 'path').write_text(f'{self.old_file}\n')
        extents = [(0, self.random.randbytes(8 * BLOCK)), (500 * MIB, self.random.randbytes(3 * BLOCK))]
        seed = struct.pack('<8sIIQQ', b'DBRDISK1', 1, BLOCK, GIB, 2) + b''.join(struct.pack('<QQ', o, len(d)) for o, d in extents) + b''.join(d for _, d in extents)
        (disk / 'data-seed.img').write_bytes(seed)
        self.old_pages = GIB // BLOCK
        self.place = lambda at: 2 * GIB + at if at < first else 8 * GIB + at - first
        self.store = int(self.tool('places.py', 'store', mac=OLD))
        said = self.tool('grow-seed.py', str(disk / 'data-seed.img')).split()
        assert said[:2] == ['pages', str(self.old_pages)]
        self.have = sorted(self.random.sample(range(self.old_pages), 400) + list(range(self.old_pages - 300, self.old_pages)))
        self.have = sorted(set(self.have))
        bitmap = bytearray(-(-self.old_pages // 32768) * BLOCK)
        self.pages = {}
        head = b'SHNGDATA' + struct.pack('<IIQ', 1, 64, self.old_pages) + bytes.fromhex(said[3]) + struct.pack('<I', 9)
        with open(self.flash, 'r+b') as f:
            for page in self.have:
                bitmap[page >> 3] |= 1 << (page & 7)
                self.pages[page] = self.random.randbytes(BLOCK)
                f.seek(self.place(self.store + (1 + len(bitmap) // BLOCK + page) * BLOCK))
                f.write(self.pages[page])
            f.seek(self.place(self.store))
            f.write((head + struct.pack('<I', zlib.crc32(head))).ljust(BLOCK, b'\0') + bytes(bitmap))

    def tool(self, name, *words, mac=NEW):
        r = subprocess.run([sys.executable, '-I', str(self.port / 'tools' / name), *words], env={**os.environ, 'BALDUR_MACOS': mac}, capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
        return r.stdout.strip()

    def env(self, mac):
        env = {**os.environ, 'PATH': f'{self.fake}:{os.environ["PATH"]}', 'FAKE': str(self.fake), 'BALDUR_MACOS': mac, 'BALDUR_TABLET_DIR': str(self.data), 'BALDUR_FLASH': str(self.flash), 'BALDUR_PART_MIB': '8'}
        env.pop('ANDROID_SERIAL', None)
        return env

    def run(self, *words, mac=NEW):
        r = subprocess.run(['bash', str(self.port / 'tools/new-disk.sh'), *map(str, words)], env=self.env(mac), capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr

    def sums(self):
        """The old file, and a sum over the parts of the flash that hold anything."""
        out, at, end = hashlib.sha256(), 0, self.flash.stat().st_size
        with open(self.flash, 'rb') as f:
            while True:
                try:
                    at = os.lseek(f.fileno(), at, os.SEEK_DATA)
                except OSError:
                    break
                hole = os.lseek(f.fileno(), at, os.SEEK_HOLE)
                f.seek(at)
                while at < hole:
                    part = f.read(min(len(ZEROS), hole - at))
                    if part != ZEROS[:len(part)]:
                        out.update(struct.pack('<Q', at) + part)
                    at += len(part)
                if at >= end:
                    break
        return out.hexdigest()


def main(folder):
    t = Tablet(folder)
    system = folder / 'system.img'
    with open(system, 'wb') as f:                                       # 19 MiB: three parts of 8, of which the second is empty
        f.truncate(19 * MIB)
        for at in (0, 7 * MIB, 18 * MIB):
            f.seek(at)
            f.write(t.random.randbytes(MIB))
    disk, size = t.port / f'local/disks/{NEW}', 5 * GIB
    new_file = t.data / f'{NEW}.img'
    small = subprocess.run([sys.executable, '-I', str(t.port / 'tools/pinned-tablet-test.py')], env=t.env(NEW), capture_output=True, text=True)
    need(small.returncode == 0 and small.stdout.count('ok  ') == 13, 'pinned-tablet-test.py: the small trial', small.stdout + small.stderr)
    with open(t.flash, 'r+b') as f:                                     # what the two small files left there
        for at in (12 * GIB, 13 * GIB):
            f.seek(at), f.write(bytes(800 * MIB))
    before = t.sums()

    code, said = t.run('look', OLD, system)
    need(code == 0 and '5 GiB; free in Android: 60 GiB, afterwards 55' in said and not new_file.exists() and not disk.exists() and t.sums() == before, 'look: 5 GiB, and nothing has changed', said)
    for what, words, mac in (('the same macOS as old and new', ('make', OLD, system), OLD), ('an old macOS without a file', ('make', 'macos-1-X', system), NEW),
                             ('no system image', ('make', OLD, folder / 'none'), NEW), ('move before there is a file', ('move', OLD), NEW), ('system before there is a file', ('system', system), NEW)):
        code, said = t.run(*words, mac=mac)
        need(code != 0 and not new_file.exists() and t.sums() == before, f'stops: {what}', said)
    (t.fake / 'free').write_text(str(24 * GIB // BLOCK))
    code, said = t.run('make', OLD, system)
    need(code != 0 and 'less than 20 GiB' in said and not new_file.exists(), 'stops: too little would be left for Android', said)
    (t.fake / 'free').write_text(str(60 * GIB // BLOCK))
    pieces = Path(f'{t.old_file}.pieces')
    kept = pieces.read_text()
    pieces.write_text(kept.replace(str(8 * GIB), str(9 * GIB)))
    code, said = t.run('make', OLD, system)
    need(code != 0 and 'does not lie where' in said and not new_file.exists(), 'stops: the old file has moved', said)
    pieces.write_text(kept)

    code, said = t.run('make', OLD, system)
    need(code == 0 and 'is made, in 4 pieces' in said, 'make: the file, in four pieces', said)
    places = dict(l.split() for l in t.tool('places.py').splitlines())
    need(int(places['bytes']) == size and places['file'] == str(new_file) and int(places['pages']) == 3 * GIB // BLOCK, 'its places for a volume of 3 GiB')
    grown, seed = (disk / 'data-seed.img').read_bytes(), (t.port / f'local/disks/{OLD}/data-seed.img').read_bytes()
    need(grown[:16] == seed[:16] and grown[24:] == seed[24:] and struct.unpack_from('<Q', grown, 16)[0] == 3 * GIB and (disk / 'data-seed.img').stat().st_mode & 0o77 == 0, 'its seed: the old one with another size')
    code, said = t.run('make', OLD, system)
    need(code == 0, 'make again: nothing to do', said)

    (t.fake / 'stall').write_text('')                                   # the first part arrives cut off once
    code, said = t.run('system', system)
    need(code == 0 and '2 parts written' in said, 'system: two parts sent, the empty one was right already', said)
    laid = [tuple(map(int, l.split()[:3])) for l in (disk / 'extents.txt').read_text().splitlines()]

    def new_bytes(at, count):
        out = b''
        with open(t.flash, 'rb') as f:
            for a, p, n in laid:
                low, high = max(a, at), min(a + n, at + count)
                if low < high:
                    f.seek(p + low - a)
                    out += f.read(high - low)
        return out
    need(new_bytes(0, 19 * MIB) == system.read_bytes(), 'system: on the flash, across all pieces')
    code, said = t.run('system', system)
    need(code == 0 and ' 0 parts written' in said, 'system again: nothing to send', said)
    code, said = t.run('move', OLD)
    need(code == 0 and f'moved: {len(t.have)} pages' in said and f'moved: the volume of {OLD}' in said, 'move: the volume is carried over', said)
    store, maps = int(places['store']), -(-int(places['pages']) // 32768)
    need(all(new_bytes(store + (1 + maps + page) * BLOCK, BLOCK) == data for page, data in t.pages.items()), 'every page of it in its new place')
    want = t.tool('grow-seed.py', str(disk / 'data-seed.img')).split()
    need(new_bytes(store, 56) == b'SHNGDATA' + struct.pack('<IIQ', 1, 64, int(want[1])) + bytes.fromhex(want[3]), 'its header names the larger volume and its seed')
    done = t.sums()
    for what, words in (('move', ('move', OLD)), ('make', ('make', OLD, system)), ('system', ('system', system))):
        code, said = t.run(*words)
        need((code != 0 and 'already' in said if what == 'move' else code == 0) and t.sums() == done, f'{what} once more: the volume in the new file stays as it is', said)
    with open(t.flash, 'rb') as f:
        same = True
        for page, data in t.pages.items():
            f.seek(t.place(t.store + (1 + -(-t.old_pages // 32768) + page) * BLOCK))
            same = same and f.read(BLOCK) == data
    need(same, 'the old volume is as it was')
    moved = Path(f'{new_file}.pieces')
    moved.write_text(moved.read_text().replace(' 0x00001088\n', ' 0x00001088\n', 1).replace(str(laid[1][1]), str(laid[1][1] + 30 * GIB), 1))
    for words in (('system', system), ('move', OLD), ('make', OLD, system)):
        code, said = t.run(*words)
        need(code != 0 and 'moved' in said and t.sums() == done, f'stops: the new file has moved ({words[0]})', said)


with tempfile.TemporaryDirectory() as made:
    main(Path(made).resolve())
sys.exit(bad != 0)

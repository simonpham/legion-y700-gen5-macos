#!/usr/bin/env python3
"""rehearse.py [GIB]: the whole way of a user's volume onto a larger disk, on this Mac with a small one (1 GiB to 4, or GIB), nothing of a tablet needed.

A new APFS disk is the seed. Files are written, changed and deleted on it; the pages that differ then are what the tablet's store holds. storemove (plain.cpp)
carries the store over, grow-seed.py enlarges the seed, and seed and store together are the new disk, as the kernel would show it. It must pass fsck before and
after `diskutil apfs resizeContainer`, and every file must have the same sum and rights. Runs in a folder of its own, which it removes; about half a minute."""
import hashlib
import importlib.util
import os
import plistlib
import random
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE.parent), str(ROOT / 'src/UniXNU/drivers/DarwinBoot/Test')]
import packed_ramdisk  # noqa: E402
spec = importlib.util.spec_from_file_location('grow_seed', HERE.parent / 'grow-seed.py'); grow_seed = importlib.util.module_from_spec(spec); spec.loader.exec_module(grow_seed)
PAGE, RAW = 4096, ['-imagekey', 'diskimage-class=CRawDiskImage']


def run(*command):
    r = subprocess.run([str(c) for c in command], capture_output=True)
    if r.returncode:
        raise SystemExit(f'{" ".join(map(str, command))}\n{(r.stderr or r.stdout).decode(errors="replace")[-800:]}')
    return r.stdout


class Disk:
    """A raw image attached; the container on it is a disk of its own."""
    def __init__(self, path, mount=True):
        found = plistlib.loads(run('hdiutil', 'attach', *RAW, '-plist', '-nobrowse', '-noverify', *([] if mount else ['-nomount']), path))['system-entities']
        self.whole = min((e['dev-entry'] for e in found), key=lambda d: (len(d), d))
        self.mount = next((e['mount-point'] for e in found if e.get('mount-point')), None)
        self.all = [e['dev-entry'] for e in found]

    def container(self):
        info = plistlib.loads(run('diskutil', 'apfs', 'list', '-plist'))
        return next(c['ContainerReference'] for c in info['Containers'] if c['DesignatedPhysicalStore'] == self.whole.removeprefix('/dev/'))

    def close(self):
        run('hdiutil', 'detach', self.whole)


def census(mount):
    out = {}
    for folder, _, files in os.walk(mount):
        for name in files:
            path = Path(folder) / name
            if '.fseventsd' in path.parts or '.Spotlight-V100' in path.parts:
                continue
            out[str(path.relative_to(mount))] = (hashlib.sha256(path.read_bytes()).hexdigest(), path.lstat().st_mode, path.lstat().st_mtime_ns)
    return out


def sparse(path, size):
    with path.open('wb') as file:
        file.truncate(size)


def main():
    small, large, dice = 1, int(sys.argv[1]) if len(sys.argv) > 1 else 4, random.Random(5)
    with tempfile.TemporaryDirectory(prefix='storemove.') as folder:
        t = Path(folder); disk = t / 'disk.img'; tool = t / 'plain'
        run('xcrun', 'clang++', '-std=c++20', '-O2', '-Wall', '-I', ROOT / 'src/UniXNU/drivers/RamBlock', HERE / 'plain.cpp', '-o', tool)
        sparse(disk, small << 30)
        device = run('hdiutil', 'attach', *RAW, '-nomount', disk).split()[0].decode()
        run('diskutil', 'apfs', 'createContainer', device)
        name = next(c['ContainerReference'] for c in plistlib.loads(run('diskutil', 'apfs', 'list', '-plist'))['Containers'] if c['DesignatedPhysicalStore'] == device.removeprefix('/dev/'))
        run('diskutil', 'apfs', 'addVolume', name, 'APFS', 'StoreMove', '-nomount'); run('hdiutil', 'detach', device)

        d = Disk(disk); first = Path(d.mount)
        for i in range(40):
            (first / f'seed{i}').write_bytes(dice.randbytes(dice.randrange(1, 60000)))
        d.close()
        seed = t / 'seed.img'
        packed_ramdisk.pack(disk, seed)
        before = disk.read_bytes()

        d = Disk(disk); user = Path(d.mount)                       # what the user does on the tablet
        for i in range(0, 40, 3):
            (user / f'seed{i}').unlink()
        for i in range(1, 40, 3):
            (user / f'seed{i}').write_bytes(dice.randbytes(dice.randrange(1, 200000)))
        for i in range(60):
            (user / f'Folder {i % 7}').mkdir(exist_ok=True); p = user / f'Folder {i % 7}' / f'Tệp {i}'; p.write_bytes(dice.randbytes(dice.choice((0, 7, 4096, 70000, 1 << 20)))); p.chmod(dice.choice((0o600, 0o644, 0o755)))
        want = census(user); d.close()
        after = disk.read_bytes(); pages = (small << 30) // PAGE
        changed = [i for i in range(pages) if before[i * PAGE:i * PAGE + PAGE] != after[i * PAGE:i * PAGE + PAGE]]

        old, new, oldstore, newstore = t / 'old', t / 'new', 3 << 20, 9 << 20       # the store as the kernel writes it (PersistOverlay.h)
        bits = bytearray(-(-pages // (8 * PAGE)) * PAGE)
        for i in changed:
            bits[i >> 3] |= 1 << (i & 7)
        import struct
        import zlib
        header = b'SHNGDATA' + struct.pack('<IIQ', 1, 64, pages) + bytes.fromhex(grow_seed.identity(seed.read_bytes()).split()[-1]) + struct.pack('<I', 1)
        with old.open('wb') as file:
            file.seek(oldstore); file.write((header + struct.pack('<I', zlib.crc32(header))).ljust(PAGE, b'\0') + bits)
            for i in changed:
                file.seek(oldstore + (1 + len(bits) // PAGE + i) * PAGE); file.write(after[i * PAGE:i * PAGE + PAGE])
            file.truncate(oldstore + (1 + len(bits) // PAGE + pages) * PAGE)
        untouched = hashlib.sha256(old.read_bytes()).hexdigest()

        grown = t / 'grown.img'; grown.write_bytes(grow_seed.grow(seed.read_bytes(), large))
        more = (large << 30) // PAGE; sums = [grow_seed.identity(p.read_bytes()).split() for p in (seed, grown)]
        newbits = -(-more // (8 * PAGE))
        sparse(new, newstore + (1 + newbits + more) * PAGE)
        print(run(tool, old, oldstore, sums[0][1], sums[0][3], new, newstore, sums[1][1], sums[1][3]).decode().strip())
        assert hashlib.sha256(old.read_bytes()).hexdigest() == untouched, 'the old store was changed'

        result = t / 'result.img'; sparse(result, large << 30)                       # seed and store together: what macOS gets to see
        with result.open('r+b') as file, new.open('rb') as store:
            for offset, data in packed_ramdisk.regions(grown.read_bytes())[1]:
                file.seek(offset); file.write(data)
            store.seek(newstore + PAGE); have = store.read(newbits * PAGE)
            for i in range(more):
                if have[i >> 3] >> (i & 7) & 1:
                    store.seek(newstore + (1 + newbits + i) * PAGE); page = store.read(PAGE); file.seek(i * PAGE); file.write(page)
        d = Disk(result, mount=False); run('fsck_apfs', '-n', '/dev/r' + d.container()); d.close()
        d = Disk(result); mounted = Path(d.mount)
        assert census(mounted) == want, 'files differ on the larger disk'
        run('diskutil', 'apfs', 'resizeContainer', d.container(), '0')
        size = os.statvfs(mounted); room = size.f_blocks * size.f_frsize
        assert census(mounted) == want, 'files differ after the enlarging'
        (mounted / 'large').write_bytes(bytes(3 << 29)); (mounted / 'large').unlink()     # 1.5 GiB would not have fitted before
        d.close()
        d = Disk(result, mount=False); run('fsck_apfs', '-n', '/dev/r' + d.container()); d.close()
        print(f'rehearse: ok, {len(want)} files the same, {len(changed)} pages carried over, the volume has {room / (1 << 30):.1f} GiB')


if __name__ == '__main__':
    main()

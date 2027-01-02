#!/usr/bin/env python3
"""tools/check-build.py: is the image that was just built the one that board.toml and the Metal driver's folder say? The image builds call it at their end.

The kernel: no function with too much stack (check-stack.py), no check of XNU's in a wrong place (check-static-keys.py), no boot word that nothing
reads (check-words.py). The payload: both lines of boot words as they stand in board.toml. The add-on for the desktop: the Metal driver of
BALDUR_NM_BUNDLE, byte for byte. An old driver or an old line starts as well as the right one, and then a test measures the wrong thing. Exit 1: don't use it."""
import hashlib, os, pathlib, struct, subprocess, sys, tomllib, zlib
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import macos_build

ROOT, OUT = macos_build.ROOT, macos_build.ROOT / macos_build.OUT
KERNEL = OUT / 'tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/mach.development.bcm2837.unstripped'
DRIVER = 'Contents/MacOS/NMAdrenoMetal'


def files_of(addon):
    """name -> content of an add-on (UniXNU's NGPUADD2: a header of 24 bytes, then name length, mode, size, packed size, name, content, both filled up to 8)"""
    if addon[:8] != b'NGPUADD2':
        raise SystemExit('desktop-addon.bin: not an add-on of the kind known here')
    at, files = 24, {}
    while at + 24 <= len(addon):
        name, _, size, packed = struct.unpack_from('<IIQQ', addon, at)
        at += 24
        if not name:
            break
        title = addon[at:at + name].decode(errors='replace').rstrip('\0')
        at += (name + 7) & ~7
        files[title] = (addon[at:at + packed], size)
        at += (packed + 7) & ~7
    return files


def driver_in(addon):
    found = [v for k, v in files_of(addon).items() if k.endswith('MacOS/NMAdrenoMetal')]
    if len(found) != 1:
        return None
    body, size = found[0]
    return body if len(body) == size else zlib.decompress(body)


def as_stored(kernel, ours):
    """each line of boot words with what stands around it in the payload, so that a word too many is seen, too: the loader's settings and the device tree"""
    return {'kernel_args': f'args = "{kernel}"'.encode(), 'baldur-boot-args': b'\0' + ours.encode() + b'\0'}


def faults(addon, driver, payload, lines):
    """what is wrong with an image, in words"""
    wrong = []
    inside = driver_in(addon)
    if inside is None:
        wrong.append('no Metal driver in the add-on for the desktop')
    elif inside != driver:
        wrong.append(f'another Metal driver is inside: {hashlib.sha256(inside).hexdigest()[:12]}, wanted {hashlib.sha256(driver).hexdigest()[:12]}')
    for what, line in lines.items():
        if line not in payload:
            wrong.append(f'the payload has other boot words than board.toml ({what})')
    return wrong


def main():
    board = macos_build.target(tomllib.loads((ROOT / 'src/UniXNU-baldur/board.toml').read_text()))
    words = board['payload']['kernel_args']
    bundle = pathlib.Path(os.environ.get('BALDUR_NM_BUNDLE') or ROOT / 'work/nm213/out/NMAdrenoMetal.bundle')
    off = [w.split('=')[1] for w in words if w.startswith('validation_disables=')]
    good = True
    for check in (['check-stack.py', KERNEL], ['check-static-keys.py', KERNEL, *off], ['check-words.py', KERNEL, bundle / DRIVER]):
        ran = subprocess.run([sys.executable, '-I', str(ROOT / 'tools' / check[0]), *map(str, check[1:])], capture_output=True, text=True)
        text = (ran.stdout + ran.stderr).strip().split('\n')
        print('\n'.join(text if ran.returncode else text[-1:]))
        good = good and not ran.returncode
    driver = (bundle / DRIVER).read_bytes()
    wrong = faults((OUT / 'runtime/desktop-addon.bin').read_bytes(), driver, (OUT / 'payload/payload.img').read_bytes(),
                   as_stored(' '.join(words), board['adt']['chosen']['string']['baldur-boot-args']))
    for line in wrong:
        print('WRONG', line)
    if good and not wrong:
        print(f'the image is as board.toml says, with the Metal driver {hashlib.sha256(driver).hexdigest()[:12]}')
    return 0 if good and not wrong else 1


if __name__ == '__main__':
    sys.exit(main())

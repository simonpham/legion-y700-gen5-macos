#!/usr/bin/env python3
"""check-build.py finds an image with an old driver, without one, with a driver stored unpacked, and with other boot words than board.toml's."""
import importlib.util, pathlib, struct, zlib
spec = importlib.util.spec_from_file_location('check_build', pathlib.Path(__file__).with_name('check-build.py'))
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


def addon(files, packed=True):
    out = b'NGPUADD2' + bytes(16)
    for name, body in files.items():
        name, kept = name.encode() + b'\0', zlib.compress(body) if packed else body
        out += struct.pack('<IIQQ', len(name), 0o755, len(body), len(kept))
        for part in (name, kept):
            out += part + bytes(-len(part) % 8)
    return out + bytes(24)


WHERE = 'Library/Graphics/NMAdrenoMetal.bundle/Contents/MacOS/NMAdrenoMetal'
new, old = b'the driver of today' * 50, b'the driver of last week' * 50
KERNEL, OURS = '-v log=1', 'baldur-sleep=3 baldur-gpu=2'
payload = b'id = "xnu"\nargs = "-v log=1"\n' + bytes(9) + b'\x1c\0\0\0baldur-sleep=3 baldur-gpu=2\0'
good = {'bin/tool': b'a tool', WHERE: new}


def expect(what, count, files, kernel=KERNEL, ours=OURS, packed=True):
    wrong = check.faults(addon(files, packed), new, payload, check.as_stored(kernel, ours))
    assert len(wrong) == count, (what, wrong)


expect('as it should be', 0, good)
expect('stored unpacked', 0, good, packed=False)
expect('an old driver', 1, {**good, WHERE: old})
expect('no driver', 1, {'bin/tool': b'a tool'})
expect('another order of words', 1, good, ours='baldur-gpu=2 baldur-sleep=3')
expect('a word too few in the payload', 1, good, ours=OURS + ' baldur-usb=2')
expect('a word too many behind it', 1, good, ours='baldur-sleep=3')
expect('a word too many before it', 1, good, ours='baldur-gpu=2')
expect('the same for the kernel\'s line', 1, good, kernel='-v')
expect('both lines and the driver', 3, {**good, WHERE: old}, kernel='-v', ours='baldur-gpu=1')
print('ok')

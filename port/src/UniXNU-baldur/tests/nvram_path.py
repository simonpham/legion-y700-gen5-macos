#!/usr/bin/env python3
"""tests/nvram_path.py [UniXNU]: programs reach the real NVRAM at IODeviceTree:/options, and there is room in it (patches/unixnu/0010).

The platform expert puts IODTNVRAM at /options and then makes plain nubs for every top-level entry its excludeList() does not name; a nub
takes its entry's place in that plane. The list is read from the source, the bank from the function that builds it, and both are walked
as XNU 12377 does it (IODTPlatformExpert::processTopLevel, IONVRAMCHRPHandler::unserializeImage).
"""
import re, struct, sys, zlib
from pathlib import Path

unixnu = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[2] / 'UniXNU'
bad = []


def check(ok, what):
    if not ok:
        bad.append(what)


def names(source, function):
    body = re.search(r'ArmDTPlatform::%s \(void\)\s*\{\s*return "([^"]*)";\s*\}' % function, source)
    assert body, f'{function}() is not a plain list any more: look at this test again'
    text = body[1].strip()
    assert text.startswith('(') and text.endswith(')'), 'OSUnserialize takes a list in round brackets'
    return re.findall(r"'([^']*)'", text[1:-1])


source = (unixnu / 'drivers/ArmDTPlatform/ArmDTPlatform.cpp').read_text()
plane = {name: 'entry' for name in ('chosen', 'cpus', 'arm-io', 'defaults', 'options', 'product', 'memory')}
for name in names(source, 'deleteList'):
    plane.pop(name, None)
plane['options'] = 'IODTNVRAM'                                   # publishNVRAM()
for name in plane:                                               # createNubs(IODTFindMatchingEntries(root, kIODTExclusive, excludeList()))
    if name not in names(source, 'excludeList'):
        plane[name] = 'IOPlatformDevice'
check(plane.get('options') == 'IODTNVRAM', f'/options is {plane.get("options")}, programs cannot write NVRAM')
for name in ('arm-io', 'defaults', 'cpus', 'chosen'):            # configure() counts the first two, drivers match on the others
    check(plane.get(name) == 'IOPlatformDevice', f'/{name} got no nub')

sys.path.insert(0, str(unixnu / 'scripts'))
from unixnu.devicetree import empty_nvram_proxy                  # noqa: E402
properties = dict(empty_nvram_proxy())
bank = properties['nvram-proxy-data']
check(struct.unpack('<I', properties['nvram-bank-size'])[0] == len(bank), 'the bank is not as long as its size says')
check(struct.unpack_from('<I', bank, 16)[0] == zlib.adler32(bank[20:]), 'the checksum is wrong: XNU panics at this')
at, room = 0, 0
while at < len(bank):
    signature, checksum, blocks, name = struct.unpack_from('<BBH12s', bank, at)
    if blocks == 0:
        break
    total = signature + sum(bank[at + 2:at + 16])
    while total > 255:
        total = (total & 255) + (total >> 8)
    check(total == checksum, f'the header at {at} has a wrong checksum')
    check(at + blocks * 16 <= len(bank), f'the partition at {at} is longer than the bank')
    if name.rstrip(b'\0') == b'common':
        room = blocks * 16 - 16
    at += blocks * 16
check(at == len(bank), f'the partitions end at {at} of {len(bank)}')
check(room >= 7400, f'{room} bytes for the variables; a Mac used for a while keeps 7,300')

for line in bad:
    print('FAILED:', line)
print('nvram_path:', f'{len(bad)} failures' if bad else f'good, {room} bytes of room')
sys.exit(bool(bad))

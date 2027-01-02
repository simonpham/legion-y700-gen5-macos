#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""move-layout.py KIT OLDCACHE NEWCACHE NAME-OLDBUILD.json NAME-NEWBUILD.json: carries a layout file (legacy-display-, net-ether-, iosurface-BUILD.json) over to the kernel file of another macOS build.
Every address is looked up by the name of what lies there; an address without a name of its own is taken as name + distance. Then everything is checked against the new kernel file: each table of methods
slot by slot with its signature number, each piece of code the layout quotes, each object's size. One doubt and nothing is written.
KIT: UniXNU/kits/XnuPrelink. Both kernel files decompressed, with symbols (mac17j). Run with python3 -I."""
import bisect, hashlib, json, re, struct, sys

kit, old_path, new_path, source, target = sys.argv[1:]
sys.path.insert(0, kit)
import kc_image  # noqa: E402


class Cache:
    def __init__(self, path):
        self.data = open(path, 'rb').read()
        self.sum = hashlib.sha256(self.data).hexdigest()
        top = kc_image.Image(self.data)
        self.fixups = top.fixups()
        self.at, self.of = {}, {}                          # address -> [(part, name)], (part, name) -> [addresses]
        self.sections = []
        for part, (_, offset) in top.entries.items():
            image = kc_image.Image(self.data, offset)
            self.sections += [(s['va'], s['va'] + s['size'], part, s['segment'] + ',' + s['name']) for s in image.sections if s['size']]
            for va, names in image.symbols().items():
                for name in names:
                    self.at.setdefault(va, []).append((part, name)); self.of.setdefault((part, name), []).append(va)
        self.sections.sort(); self.order = sorted(self.at); self.image = top

    def section(self, va):
        i = bisect.bisect_right(self.sections, (va, 1 << 64)) - 1
        return self.sections[i] if i >= 0 and va < self.sections[i][1] else None

    def callers(self, number, part):
        """how often the code of a part signs or checks with this number (MOVK Xn, #number, LSL #48)"""
        want = 0xf2e00000 | number << 5
        return sum(w & 0xffffffe0 == want for start, end, p, name in self.sections if p == part and name.endswith('__text')
                   for w in struct.unpack(f'<{(end - start) // 4}I', self.image.read(start, (end - start) & ~3)))

    def read(self, va, length):
        for start, end, _, _ in self.sections:
            if start <= va < end:
                return self.image.read(va, length)
        raise ValueError(hex(va))


old, new = Cache(old_path), Cache(new_path)
doubts, by_distance = [], []


def move(va, where):
    for base in (va, old.order[bisect.bisect_right(old.order, va) - 1]):
        for key in old.at.get(base, ()):
            a, b = old.of[key], new.of.get(key, [])
            if len(a) == len(b):                           # a name that stands several times: the same place in the row
                if base != va:
                    by_distance.append(f'{where}: {key[1]} + {va - base:#x}')
                return sorted(b)[sorted(a).index(base)] + va - base
    for start, end, part, name in old.sections:            # the edge of a section
        if va in (start, end):
            found = [s for s in new.sections if s[2:] == (part, name)]
            if len(found) == 1:
                return found[0][va == end]
    doubts.append(f'{where}: nothing in the new kernel file for {va:#x} {old.at.get(va)}')
    return va


def walk(value, where=''):
    if isinstance(value, dict):
        return {k: walk(v, f'{where}.{k}') for k, v in value.items()}
    if isinstance(value, list):
        return [walk(v, f'{where}[{i}]') for i, v in enumerate(value)]
    if isinstance(value, str) and re.fullmatch(r'0xfffffe[0-9a-f]{10}', value):
        return f'{move(int(value, 16), where):#x}'
    return value


layout = json.load(open(source))
if layout['kernelcache_sha256'] != old.sum:
    raise SystemExit(f'{source} belongs to another kernel file than {old_path}')
builds = [re.fullmatch(r'.*-([0-9]+[A-Z][0-9]+[a-z]?)\.json', path).group(1) for path in (source, target)]   # NAME-BUILD.json
moved = {k: v.replace(*builds) if k in ('build', 'comment') else v for k, v in walk(layout).items()}
moved['kernelcache_sha256'] = new.sum

# A method the class only inherits and does not write itself (pure) stands in its table with another number than Apple's callers use; the layout has the callers'. That is right as long as no
# caller uses the table's, and as many use the layout's as before.
def callers_number(cache, address, number, seen):
    part = cache.section(int(side[table], 16))[2].replace('-DCP', '')
    return address == side.get('pure_target') and seen[0] == int(address, 16) and not cache.callers(seen[3], part) and new.callers(number, part) == old.callers(number, part)


checked, pure = 0, 0
for table, slots in (('vtable', 'slots'), ('interface_vtable', 'interface_slots')):
    if table not in moved:
        continue
    for cache, side in ((old, layout), (new, moved)):      # the old one too: a check that fails there would say nothing about the new one
        base = int(side[table], 16)
        for i, (address, number) in enumerate(side[slots]):
            f = cache.fixups.get(base + 8 * i)
            if f and f[0] == int(address, 16) and f[3] != int(number, 16) and callers_number(cache, address, int(number, 16), f):
                pure += 1
            elif not f or f[0] != int(address, 16) or f[3] != int(number, 16):
                doubts.append(f'{table} slot {i}: the layout says {address} {number}, the kernel file {f and (hex(f[0]), hex(f[3] or 0))}')
            checked += 1
for address, code in moved.get('checks', []):
    if new.read(int(address, 16), len(code) // 2).hex() != code:
        doubts.append(f'the code at {address} is not the quoted one')
    checked += 1
for table, size in (('vtable', 'instance_size'), ('interface_vtable', 'interface_instance_size')):
    if size not in moved:
        continue
    name = next(n for _, n in new.at[int(moved[table], 16) - 16] if n.startswith('__ZTV'))[5:]
    for cache in (old, new):
        makers = [v for k, vs in cache.of.items() if k[1] == f'__ZN{name}9MetaClassC2Ev' for v in vs]
        found = [w >> 5 & 0xffff for m in makers for w in struct.unpack('<32I', cache.read(m, 128)) if w & 0xffe0001f == 0x52800003][:1]
        if found != [int(str(moved[size]), 0)]:
            doubts.append(f'{name}: the layout says {moved[size]}, its maker {[hex(v) for v in found]}')
        checked += 1

print(f'{source.rsplit("/", 1)[-1]}: {checked} checks, {pure} pure methods with the callers\' number, {len(by_distance)} places by distance, {len(doubts)} doubts')
for line in by_distance[:12] + doubts[:20]:
    print('   ', line)
if doubts:
    raise SystemExit(1)
json.dump(moved, open(target, 'w'), indent=1); open(target, 'a').write('\n')

#!/usr/bin/env python3
"""kcdiff.py KIT OLD NEW KEXT...: what changed between two macOS kernel files in the parts our drivers build on (decompressed kernelcaches with symbols, e.g. mac17j).
For each kext: every function by name, its instructions compared with addresses taken out (branches, ADR/ADRP and what adds to them), and every table of virtual methods slot by slot with its signature number.
KIT: UniXNU/kits/XnuPrelink (kc_image). Run with python3 -I."""
import collections, struct, sys

LIMIT = 12 if "-a" not in sys.argv else 1 << 20          # -a: all names
kit, old, new, *kexts = [a for a in sys.argv[1:] if a != "-a"]
sys.path.insert(0, kit)
import kc_image  # noqa: E402


class Cache:
    def __init__(self, path):
        self.data = open(path, 'rb').read()
        self.top = kc_image.Image(self.data)
        self.images = {}
        self.fixups = self.top.fixups()
        self.names = {}
        for entry in ['com.apple.kernel'] + [e for e in self.top.entries if e != 'com.apple.kernel']:
            for va, names in self.image(entry).symbols().items():
                self.names.setdefault(va, sorted(names)[0])

    def image(self, entry):
        if entry not in self.images:
            image = self.images[entry] = kc_image.Image(self.data, self.top.entries[entry][1])
            found = image.symbols()                        # read once: every later question is a look into it
            image.symbols = lambda: found
        return self.images[entry]

    def functions(self, entry):
        """name -> masked code; a name that stands for several functions gets all of them"""
        image = self.image(entry)
        starts = sorted(image.function_starts())
        out = collections.defaultdict(list)
        symbols = image.symbols()
        for i, va in enumerate(starts):
            end = starts[i + 1] if i + 1 < len(starts) else None
            if end is None or end - va > 1 << 18:
                continue
            code = image.read(va, end - va)
            name = sorted(symbols.get(va, ['?']))[0]
            out[name].append(masked(code))
        return out

    def tables(self, entry):
        """vtable name -> [(method's name, signature number)]"""
        image = self.image(entry)
        out = {}
        for va, names in image.symbols().items():
            for name in names:
                if not name.startswith('__ZTV'):
                    continue
                slots, site = [], va + 16
                while (f := self.fixups.get(site)) and len(slots) < 900 and not any(n.startswith('__ZTV') for n in image.symbols().get(site, ())):
                    slots.append((self.names.get(f[0], '?'), f[3]))
                    site += 8
                out[name] = slots
        return out


def masked(code):
    words = list(struct.unpack(f'<{len(code) // 4}I', code))
    page = set()                                           # registers that hold a page's address
    for i, w in enumerate(words):
        if w & 0x1f000000 == 0x10000000:                   # ADR, ADRP
            page.add(w & 31); words[i] = w & 0x9f00001f
        elif w & 0x7c000000 == 0x14000000:                 # B, BL
            words[i] = w & 0xfc000000
        elif w & 0x7f800000 == 0x11000000 and w >> 5 & 31 in page:   # ADD immediate
            page.discard(w >> 5 & 31); words[i] = w & ~0x3ffc00
        elif w & 0x3b000000 == 0x39000000 and w >> 5 & 31 in page:   # load, store with an unsigned offset
            words[i] = w & ~0x3ffc00
        elif w & 0xff000000 == 0x58000000:                 # LDR literal
            words[i] = w & 0xff00001f
    while words and words[-1] in (0, 0xd503201f, 0xd4200020):
        words.pop()
    return tuple(words)


a, b = Cache(old), Cache(new)
for kext in kexts:
    if kext not in a.top.entries or kext not in b.top.entries:
        print(f'{kext}: {"gone" if kext in a.top.entries else "new" if kext in b.top.entries else "in neither"}'); continue
    fa, fb = a.functions(kext), b.functions(kext)
    gone, added = sorted(set(fa) - set(fb)), sorted(set(fb) - set(fa))
    other = [n for n in fa if n in fb and sorted(fa[n]) != sorted(fb[n])]
    ta, tb = a.tables(kext), b.tables(kext)
    tables = [n for n in ta if ta[n] != tb.get(n)]
    print(f'{kext}: {sum(map(len, fa.values()))} functions, {len(other)} differ, {len(gone)} gone, {len(added)} new; {len(ta)} tables of methods, {len(tables)} differ')
    for title, names in (('differ', other), ('gone', gone), ('new', added), ('tables', tables)):
        if names:
            print(f'    {title}: ' + ', '.join(names[:LIMIT]) + (' …' if len(names) > LIMIT else ''))

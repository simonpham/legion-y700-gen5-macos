#!/usr/bin/env python3
"""cachediff.py [-a] OLDDIR NEWDIR IMAGE...: what changed in libraries of the shared cache between two macOS builds (kcdiff.py does the same for the kernel file).
OLDDIR, NEWDIR: System/Library/dyld of both SystemOS images. IMAGE: a library's name, as ipsw (brew install blacktop/tap/ipsw) takes it.
For each: every function with a name, from its start to the next one, its instructions compared with addresses taken out. -a: all names. Run with python3 -I."""
import bisect
import concurrent.futures
import importlib.util
import re
import struct
import subprocess
import sys
from pathlib import Path

LIMIT = 1 << 20 if "-a" in sys.argv else 25
source = (Path(__file__).resolve().parent / "kcdiff.py").read_text()
scope = {"struct": struct}
exec(source[source.index("def masked("):source.index("\na, b = ")], scope)        # one rule for what an address is
masked = scope["masked"]


class Cache:
    def __init__(self, folder):
        self.folder, self.maps, self.open = Path(folder), [], {}
        for path in self.folder.glob("dyld_shared_cache_arm64e*"):
            if path.name.endswith((".map", ".symbols", ".atlas")):
                continue
            with path.open("rb") as file:
                head = file.read(0x1000)
            if not head.startswith(b"dyld_v1"):
                continue
            at, count = struct.unpack_from("<2I", head, 16)
            for i in range(count):
                address, size, offset = struct.unpack_from("<3Q", head, at + 32 * i)
                self.maps.append((address, size, offset, path))
        self.maps.sort(key=lambda m: m[0])

    def read(self, address, size):
        m = self.maps[bisect.bisect_right([m[0] for m in self.maps], address) - 1]
        if address >= m[0] + m[1]:
            return b""
        file = self.open.setdefault(m[3], m[3].open("rb"))
        file.seek(address - m[0] + m[2])
        return file.read(min(size, m[0] + m[1] - address))

    def functions(self, image):
        text = subprocess.run(["ipsw", "--no-color", "dyld", "symaddr", str(self.folder / "dyld_shared_cache_arm64e"), "--image", image], capture_output=True, text=True).stdout
        names = {}
        for address, name in re.findall(r"^(0x[0-9a-f]+):\s+\(\w+\|__TEXT\.__text\)\s+(\S+)", text, re.M):
            names.setdefault(int(address, 16), set()).add(name)
        starts, out = sorted(names), {}
        if not starts:
            return out
        whole = self.read(starts[0], starts[-1] - starts[0] + 4096)
        for i, va in enumerate(starts[:-1]):
            code = whole[va - starts[0]:starts[i + 1] - starts[0]]
            for name in names[va]:
                out[name] = masked(code[:len(code) & ~3])
        return out


def compare(image):
    old, new = (Cache(folder).functions(image) for folder in folders)
    gone, added = sorted(set(old) - set(new)), sorted(set(new) - set(old))
    other = sorted(n for n in old if n in new and old[n] != new[n])
    lines = [f"{image}: {len(old)} functions with a name, {len(other)} differ, {len(gone)} gone, {len(added)} new"]
    for title, names in (("differ", [f"{n} ({len(old[n])} -> {len(new[n])})" for n in other]), ("gone", gone), ("new", added)):
        if names:
            lines.append(f"    {title}: " + ", ".join(names[:LIMIT]) + (" …" if len(names) > LIMIT else ""))
    return "\n".join(lines)


if __name__ == "__main__":
    folders, images = [a for a in sys.argv[1:] if a != "-a"][:2], [a for a in sys.argv[1:] if a != "-a"][2:]
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for text in pool.map(compare, images):
            print(text, flush=True)

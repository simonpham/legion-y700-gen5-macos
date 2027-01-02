#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""move-fixups.py OLDDIR NEWDIR [BOARD.TOML]: finds the places of board.toml's text_fixups again in the shared cache of another macOS build.
A place is known by the code around it: 32 instructions on each side, or 48 after it or before it where one side was changed, without what holds addresses
(branches, ADR, ADRP and the numbers that go with them, literals). That must come exactly once in the old file, where the place is known, and exactly once in
the new one (the same file, or any other if it is not there), with the same instruction at the place itself. Check what it finds all the same: ipsw dyld a2s.
OLDDIR, NEWDIR: System/Library/dyld of both SystemOS images. Prints the new lines; nothing is written. Run with python3 -I."""
import re
import struct
import sys
import tomllib
from pathlib import Path

SIDES = ((32, 32), (0, 48), (48, 0))                       # instructions before and from the place on


def pattern(code: bytes, at: int, before: int, after: int) -> tuple[bytes, int]:
    """(regular expression, distance of the place from where it matches) for the code around `at`."""
    first = at - before * 4
    words = struct.unpack(f"<{before + after + 1}I", code[first:at + 4 * after + 4])
    page, parts = set(), []                                # registers that hold a page's address
    for i, w in enumerate(words):
        free = False
        if w & 0x1F000000 == 0x10000000:                   # ADR, ADRP
            page.add(w & 31); free = True
        elif w & 0x7C000000 == 0x14000000 or w & 0xFF000000 == 0x58000000:   # B, BL, LDR literal
            free = True
        elif w & 0x7F800000 == 0x11000000 and w >> 5 & 31 in page:           # ADD immediate
            page.discard(w >> 5 & 31); free = True
        elif w & 0x3B000000 == 0x39000000 and w >> 5 & 31 in page:           # load, store with an unsigned offset
            free = True
        if free and first + 4 * i == at:
            raise SystemExit("the place itself holds an address")
        parts.append(b"...." if free else re.escape(struct.pack("<I", w)))
    lead = next(i for i, part in enumerate(parts) if part != b"....")
    return b"".join(parts[lead:]), at - first - 4 * lead


def places(path: Path, expression: re.Pattern) -> list[int]:
    data, at, found = path.read_bytes(), 0, []
    while m := expression.search(data, at):
        if m.start() % 4 == 0:
            found.append(m.start())
        at = m.start() + 1
    return found


def find(folder: Path, name: str, expression: re.Pattern) -> list[tuple[str, int]]:
    if (folder / name).is_file() and (found := places(folder / name, expression)):
        return [(name, at) for at in found]
    return [(path.name, at) for path in sorted(folder.glob("dyld_shared_cache_arm64e*")) if path.name != name and path.stat().st_size > 1 << 20
            and path.suffix[1:].isdigit() for at in places(path, expression)]


def main() -> None:
    old, new = Path(sys.argv[1]), Path(sys.argv[2])
    board = Path(sys.argv[3]) if len(sys.argv) > 3 else Path(__file__).resolve().parents[1] / "board.toml"
    overrides = tomllib.loads(board.read_text())["os_overrides"]
    fixups = next(t["payload"]["text_fixups"] for t in overrides.values() if "text_fixups" in t.get("payload", {}))
    lines, doubts = [], 0
    for fixup in fixups:
        name, offset, before, after = fixup.split(",")
        offset, code = int(offset, 16), (old / name).read_bytes()
        if code[offset:offset + 4] != bytes.fromhex(before):
            raise SystemExit(f"{fixup}: the old cache has {code[offset:offset + 4].hex()} there")
        for sides in SIDES:
            text, into = pattern(code, offset, *sides)
            expression = re.compile(text, re.S)
            here = places(old / name, expression)
            there = find(new, name, expression) if here == [offset - into] else []
            if len(there) == 1:
                break
            print(f"{fixup}: {sides[0]} before, {sides[1]} after: {len(here)} in the old file, {len(there)} in the new cache")
        else:
            doubts += 1; continue
        file, at = there[0][0], there[0][1] + into
        lines.append(f'  "{file},{at:x},{before},{after}",')
        print(f"{fixup} -> {file},{at:x}")
    if doubts:
        raise SystemExit(f"{doubts} not found for certain: nothing to take over")
    print("text_fixups = [\n" + "\n".join(lines) + "\n]")


if __name__ == "__main__":
    main()

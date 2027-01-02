#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""scripts/baldur_places.py: places of Apple's extensions are looked up by name, exactly one each; and no driver's source holds such a place as a number,
which would be another function in the next macOS. python3 -I tests/apple_places.py"""
import re
import sys
from pathlib import Path

BOARD = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(BOARD / "scripts"))
from baldur_places import find_places  # noqa: E402

FIXED = re.compile(r"0xfffffe[0-9a-f]{10}", re.I)                # where the kernel file's extensions stand


def without_comments(text: str) -> str:
    """The comments' letters go, their line ends stay."""
    return re.sub(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', lambda m: m.group(0) if m.group(0)[0] == '"' else re.sub(r"[^\n]", " ", m.group(0)), text, flags=re.S)


def fixed_places(text: str) -> list[int]:
    return [text[:m.start()].count("\n") + 1 for m in FIXED.finditer(without_comments(text))]


class Image:
    """As XnuPrelink's kc_image.Image: the whole file names its parts, a part has names for addresses."""
    entries = {"kext.a": (0, 1), "kext.b": (0, 2)}

    def __init__(self, data, offset=0):
        self.part = offset

    def symbols(self):
        return {1: {0x10: ["_one", "_also"], 0x20: ["_twice"], 0x30: ["_twice"]}, 2: {0x40: ["_one"]}}[self.part]


def refuses(wanted: dict) -> bool:
    try:
        find_places(Image, b"", wanted)
    except SystemExit:
        return True
    return False


assert find_places(Image, b"", {"kOne": ("kext.a", "_one"), "kAlso": ("kext.a", "_also"), "kOther": ("kext.b", "_one")}) == {"kOne": 0x10, "kAlso": 0x10, "kOther": 0x40}
assert refuses({"k": ("kext.a", "_twice")}), "a name with two places"
assert refuses({"k": ("kext.a", "_gone")}), "a name that is gone"
assert refuses({"k": ("kext.c", "_one")}), "an extension that is gone"

assert fixed_places("a\nconstexpr uintptr_t k = 0xfffffe000ac2e954ull; // x\n") == [2]
assert fixed_places('// 0xfffffe000ac2e954\n/* 0xfffffe000ac2e954\n */ "// no comment" 0xFFFFFE000AC2E954') == [3]
sources = [p for p in sorted((BOARD / "package").rglob("*")) if p.suffix in (".c", ".cpp", ".h", ".inc", ".S", ".mm", ".m") and "tests" not in p.parts]
assert len(sources) > 100
found = [f"{p.relative_to(BOARD)}:{line}" for p in sources for line in fixed_places(p.read_text(errors="replace"))]
assert not found, "a fixed place of Apple's kernel file (use scripts/baldur_places.py): " + ", ".join(found)
print(f"apple_places: ok, {len(sources)} source files without a fixed place")

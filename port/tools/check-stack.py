#!/usr/bin/env python3
"""check-stack.py MACHO...: no function of our drivers may take more than 3000 bytes of the kernel's stack for itself.

A kernel thread has 16 KiB for the whole chain of calls, macOS's own included, and a chain that needs more restarts the machine. MACHO is a
kernel with symbols (logs/symbols/kernel-buildN) or a driver's compiled .o files. The size is read from the code: what a function takes off the
stack pointer. Exit 1 names the functions; `clang -Rpass-analysis=stack-frame-layout` then tells which variable it is. Usual causes: a reply
buffer as a local variable, and `object = Type{}`, which builds the new object on the stack before it is copied.
"""
import array, bisect, re, struct, subprocess, sys

LIMIT = 3000
OURS = re.compile(r"\(anonymous namespace\)|baldur|sm8750|sm8850|nativeadreno|native_|nativeufs|nativeram|iceland|ath12k|vtwire|ufs", re.I)
# Not ours to change, or run once at most: UniXNU's key store and drivers, and a test that hangs the machine on purpose.
KNOWN = {"refKeyCall", "needsAcquireWorkScoped", "attachStore", "clientRound", "nativeAdrenoMailboxPoller", "powerHangTest"}


def code_sections(data):
    offset = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, size = struct.unpack_from("<II", data, offset)
        if command == 0x19:  # LC_SEGMENT_64
            for k in range(struct.unpack_from("<I", data, offset + 64)[0]):
                at = offset + 72 + 80 * k
                address, length, where = struct.unpack_from("<QQI", data, at + 32)
                if struct.unpack_from("<I", data, at + 64)[0] & 0x80000400 and length:
                    yield address, length, where
        offset += size


def frames(path):
    """(bytes, name) of every function in the file that takes any, and how many functions there are."""
    data = open(path, "rb").read()
    if data[:4] != b"\xcf\xfa\xed\xfe":
        raise SystemExit(f"{path}: not a 64-bit Mach-O file")
    sections, symbols = list(code_sections(data)), {}
    for line in subprocess.run(["nm", "-n", path], capture_output=True, text=True).stdout.splitlines():
        word = line.split(" ", 2)
        if len(word) == 3 and word[0] and word[1] in "tTsS" and not word[2].startswith(("ltmp", "l_")):
            address = int(word[0], 16)
            if any(a <= address < a + n for a, n, _ in sections):
                symbols.setdefault(address, word[2])
    starts, taken = sorted(symbols), {}
    for address, length, where in sections:
        for i, word in enumerate(array.array("I", data[where:where + length // 4 * 4])):
            if word & 0xFF8003FF == 0xD10003FF:  # sub sp, sp, #n
                k = bisect.bisect_right(starts, address + 4 * i) - 1
                taken[k] = taken.get(k, 0) + ((word >> 10 & 0xFFF) << (12 if word >> 22 & 1 else 0))
    names = subprocess.run(["c++filt"], input="\n".join(symbols[a] for a in starts), capture_output=True, text=True).stdout.split("\n")
    return [(size, names[k]) for k, size in taken.items() if k >= 0], len(starts)


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    bad, seen, largest, functions = [], 0, (0, ""), 0
    for path in sys.argv[1:]:
        found, count = frames(path)
        functions += count
        for size, name in found:
            plain = re.sub(r"\(anonymous namespace\)::|<[^<>]*(<[^<>]*>)?[^<>]*>", "", name).split("(")[0].split("::")[-1].split(" ")[-1].lstrip("_")
            if not OURS.search(name) or plain in KNOWN:
                continue
            seen += 1
            largest = max(largest, (size, name))
            if size > LIMIT:
                bad.append((size, name))
    if not functions:
        raise SystemExit("no functions with names in there: nothing was checked")
    for size, name in sorted(bad, reverse=True):
        print(f"{size} bytes of stack in one function: {name[:150]}")
    print(f"stack: {seen} functions of ours looked at, the largest takes {largest[0]} bytes, {len(bad)} over {LIMIT}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

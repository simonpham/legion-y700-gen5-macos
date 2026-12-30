#!/usr/bin/env python3
"""tools/misc-request.py MISC.img [CLEARED.img]: what a copy of the partition `misc` asks the boot loader and Android's recovery to do, and with a second
name a copy without that request. The request is Android's struct bootloader_message, the first 2048 bytes: command 32, status 32, recovery 768, stage 32,
reserved. Everything after it stays as it is (at 32 KiB stands the state of Android's updates). The first file is never changed."""
import re, sys
from pathlib import Path

SIZE, REQUEST = 1 << 20, 2048
KNOWN = {"boot-recovery", "boot-fastboot", "bootonce-bootloader", ""}


def request(data):
    text = lambda a, n: data[a:a + n].split(b"\0")[0].decode("ascii", "replace")
    return text(0, 32), text(32, 32), text(64, 768)


def main(argv):
    if len(argv) not in (2, 3):
        sys.exit(__doc__)
    data = Path(argv[1]).read_bytes()
    if len(data) != SIZE:
        sys.exit(f"{argv[1]} has {len(data)} bytes, misc has {SIZE}: not this partition")
    command, status, words = request(data)
    print(f"command: {command or '(none)'}\nstatus:  {status or '(none)'}\nrequest: {' | '.join(words.split(chr(10))) or '(none)'}")
    if re.search(r"^--wipe_(data|ab)", words, re.M):
        print("!! ERASES WITHOUT ASKING: this must never reach the recovery")
    elif "--prompt_and_wipe_data" in words:
        print("!  asks on the screen first whether to erase")
    if command not in KNOWN:
        print("!  a command I do not know: look at it before clearing")
    if len(argv) == 3:
        out = Path(argv[2])
        if out.exists():
            sys.exit(f"{out} exists already: choose another name")
        out.write_bytes(bytes(REQUEST) + data[REQUEST:])
        again = out.read_bytes()
        assert len(again) == SIZE and again[REQUEST:] == data[REQUEST:] and request(again) == ("", "", "")
        print(f"written: {out}, only the first {REQUEST} bytes differ")


if __name__ == "__main__":
    main(sys.argv)

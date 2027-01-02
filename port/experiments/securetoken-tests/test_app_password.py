#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Host tests: python3 test_app_password.py   (Mac only; no kernel, no device, changes nothing outside build/)

The account's password for programs' dialogs (UniXNU's AppleKeyStoreState, NativeKeyStorePassword.h and NativeKeyStorePasswordCalls.h):
1. password_pure.cpp: the record of an account against plistlib and hashlib, requests and messages against what is written here in Python.
2. password_client.cpp: the patched NativeKeyStoreEvents.cpp from open() to externalMethod(), with files, accounts and AppleCredentialManager in memory.
The record is made by the function that makes the tablet's own account. All C++ with the address and undefined behaviour sanitizers.
"""
import hashlib, importlib.util, os, plistlib, struct, subprocess, sys
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parents[1]
build = here / "build"
aks, svc = root / "src/UniXNU/drivers/AppleKeyStoreState", root / "src/UniXNU-baldur/package/BaldurMacos27Services"
build.mkdir(parents=True, exist_ok=True)
checks = 0


def check(condition, what):
    global checks
    checks += 1
    if not condition:
        raise SystemExit("FAILED: " + what)


def compile(out, *sources, extra=()):
    return subprocess.Popen(["c++", "-std=gnu++20", "-O2", "-g", "-Wall", "-Wextra", "-Werror", "-fno-sanitize-recover=all", "-fsanitize=address,undefined",
                             *extra, "-I", str(aks), *map(str, sources), "-o", str(build / out)])


both = [compile("password-pure", here / "password_pure.cpp"),
        compile("password-client", here / "password_client.cpp", svc / "AppleKeyStoreHooks.cpp",
                extra=["-isystem", str(here / "fake"), "-DXNU_TARGET_OS_OSX=1", "-Wno-builtin-macro-redefined"])]
if any([p.wait() for p in both]):
    raise SystemExit("FAILED: does not compile")
driver = subprocess.Popen([str(build / "password-pure")], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def ask(*words):
    driver.stdin.write(" ".join(w.hex() or "-" if isinstance(w, bytes) else str(w) for w in words) + "\n")
    driver.stdin.flush()
    line = driver.stdout.readline()
    if not line:
        raise SystemExit("FAILED: the driver stopped (sanitizer report above)")
    return line.split()


binary = lambda o: plistlib.dumps(o, fmt=plistlib.FMT_BINARY)
OK, BAD, UNSUPPORTED = "0", "e00002c2", "e00002c7"

# ---- the record of an account, as the tablet's was made ----
sys.path.insert(0, str(root / "src/UniXNU/scripts"))
spec = importlib.util.spec_from_file_location("seed", root / "src/UniXNU/scripts/make-macos-data-seed.py")
seed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(seed)
written = {}
seed.write_root = lambda path, data, mode: written.update({path.name: data})
pw = b"correct horse"
try:
    seed.add_user(build / "nothing", "me", pw.decode(), 501, "Me")
except OSError:
    pass                                                                       # its groups come after the record
record = written["me.plist"]
whole = plistlib.loads(record)
stored = plistlib.loads(whole["ShadowHashData"][0])["SALTED-SHA512-PBKDF2"]
words = lambda uid, s: [str(uid), s["entropy"].hex(), s["salt"].hex(), str(s["iterations"])]
check(ask("record", record) == words(501, stored), "the record of the tablet's own account")
check(ask("matches", record, pw) == ["1"], "its password")
for name, p in (("shorter", pw[:-1]), ("longer", pw + b"x"), ("empty", b""), ("other case", pw.upper()), ("1024 bytes", b"x" * 1024), ("a byte in front", b"\0" + pw)):
    check(ask("matches", record, p) == ["0"], "a wrong password, " + name)


def shadow(**change):
    s = {"entropy": hashlib.pbkdf2_hmac("sha512", pw, b"s" * 32, 1000, 128), "salt": b"s" * 32, "iterations": 1000} | change
    return {k: v for k, v in s.items() if v is not None}


def account(hash=None, **change):
    r = {"uid": ["501"], "name": ["me"], "ShadowHashData": [binary({"SALTED-SHA512-PBKDF2": hash or shadow()})]} | change
    return {k: v for k, v in r.items() if v is not None}


good = words(501, shadow())
check(ask("record", binary(account())) == good, "a small record")
for size in (200, 5000, 70000, 900000):                                        # the picture of the account: tables of 1, 2, 3 and 4 bytes
    big = binary(account(jpegphoto=[os.urandom(size)], realname=["Nguyễn Ánh 🦊"], **{"Schlüssel": ["x"], "long" * 9: ["y" * 300]}))
    width = big[-26]
    check(ask("record", big) == (good if width != 3 else ["closed"]), f"a record with {size} bytes of picture, table of {width}")
many = binary(account(**{f"key{i}": [f"value {i}"] for i in range(400)}))
check(many[-25] == 2 and ask("record", many) == good, "more than 255 things in a record")
unicode_hash = binary({"SALTED-SHA512-PBKDF2": shadow(), "SRP-RFC5054-4096-SHA512-PBKDF2": {"verifier": os.urandom(512), "salt": b"x" * 32, "iterations": 5}})
check(ask("record", binary(account(ShadowHashData=[unicode_hash]))) == good, "other kinds of hash next to ours")
# whose it is
for uid in (["0"], ["500"], ["2147483647"]):
    check(ask("record", binary(account(uid=uid)))[0] == str(int(uid[0])), f"uid {uid}")
for uid in ([], ["501", "502"], ["2147483648"], ["99999999999"], ["-501"], ["501 "], [""], ["0x1f5"], [501], "501", None, [b"501"], ["５０１"]):
    check(ask("record", binary(account(uid=uid)))[0] == "-", f"uid {uid!r}")
# hashes that are not one
for change in ({"entropy": None}, {"salt": None}, {"iterations": None}, {"entropy": b"e" * 127}, {"entropy": b"e" * 129}, {"salt": b"s" * 31}, {"salt": b""}, {"iterations": 0},
               {"iterations": 10000001}, {"iterations": 2**32 + 1000}, {"iterations": -1}, {"iterations": "1000"}, {"entropy": "e" * 128}, {"iterations": 1000.0}, {"salt": ["s"]}):
    check(ask("record", binary(account(shadow(**change)))) == ["501", "-"], f"hash with {list(change)[0]} {str(change)[:60]}")
check(ask("record", binary(account(shadow(iterations=10000000))))[3] == "10000000", "the most rounds")
for data in ([], [b""], [b"x" * 200], [binary({})], [binary([])], [binary({"SALTED-SHA512-PBKDF2": []})], [binary({"SALTED-SHA512": shadow()})],
             [binary({"SALTED-SHA512-PBKDF2": shadow()})] * 2, [binary({"SALTED-SHA512-PBKDF2": shadow(), "x": b"x" * 4096})], ["text"],
             [plistlib.dumps({"SALTED-SHA512-PBKDF2": shadow()})], None):
    check(ask("record", binary(account(ShadowHashData=data))) == ["501", "-"], f"ShadowHashData {str(data)[:50]}")
for other in (plistlib.dumps(account()), b"", b"bplist00", b"bplist00" + bytes(33), b"bplist01" + record[8:], record[:-1], record + b"\0", record[1:]):
    check(ask("record", other)[0] == "closed" or ask("record", other) == ["-", "-"], "not a binary list: " + other[:12].hex())
check(ask("record", binary(["uid", "501"])) == ["-", "-"], "a list, not a dictionary")
# lists that no program writes: numbers and lengths of 16 bytes, a length that runs over the end of the objects, the last object missing
def craft(objects, top=0):
    out, at = b"bplist00", []
    for o in objects:
        at.append(len(out)); out += o
    return out + b"".join(struct.pack(">I", a) for a in at) + bytes(6) + b"\4\1" + struct.pack(">3Q", len(objects), top, len(out))


text, blob = (lambda s: bytes([0x50 | len(s)]) + s if len(s) < 15 else b"\x5f\x10" + bytes([len(s)]) + s), (lambda b: b"\x4f\x11" + struct.pack(">H", len(b)) + b)
made = shadow()


def by_hand(rounds=b"\x11" + struct.pack(">H", 1000), entropy=blob(made["entropy"]), uid=b"\x53501", last=b""):
    inner = craft([b"\xd1\1\2", text(b"SALTED-SHA512-PBKDF2"), b"\xd3\3\4\5\6\7\x08", text(b"entropy"), text(b"salt"), text(b"iterations"), entropy, blob(made["salt"]), rounds])
    return craft([b"\xd2\1\2\3\4", text(b"uid"), text(b"ShadowHashData"), b"\xa1\5", b"\xa1\6", uid, blob(inner)] + ([last] if last else []), 7 if last else 0)


check(plistlib.loads(by_hand())["uid"] == ["501"] and ask("record", by_hand()) == good, "a list made by hand")
for top in (0, 1):
    wide = struct.pack(">2Q", top, 1000)
    check(ask("record", by_hand(rounds=b"\x14" + wide)) == ["501", "-"], "a number of 16 bytes")
    check(ask("record", by_hand(entropy=b"\x4f\x14" + struct.pack(">2Q", top, 128) + made["entropy"])) == ["501", "-"], "a length of 16 bytes")
for last in (b"\xdf\x13", b"\xdf\x13" + bytes(6), b"\xdf", b"\xdf\x53", b"\x4f\x13", b"\xd1", b"\xdf\x13" + bytes(6) + b"\1"):
    check(ask("record", by_hand(last=last)) == ["-", "-"], "a list that runs over its end: " + last.hex())
# The length of the top object lies in the table behind it, 51,208 things: each key there is "uid", and its value would be 50 KB behind the list.
inside = b"bplist00" + b"\x53uid" + bytes(190) + b"\xdf\x11"
table = bytearray([200, 8] + [8] * 248); table[249] = 202
check(ask("record", inside + table + bytes(6) + b"\1\1" + struct.pack(">3Q", 250, 249, len(inside))) == ["-", "-"], "a length inside the table")
broken = bytearray(by_hand()); broken[-16:-8] = struct.pack(">Q", 7)
check(ask("record", bytes(broken)) == ["-", "-"], "the top object is not there")
# a key twice: which one counts?
twice = bytearray(binary(account(uie=["502"])))
twice[twice.index(b"\x53uie") + 3] = ord("d")
check(plistlib.loads(bytes(twice))["uid"] in (["501"], ["502"]) and ask("record", bytes(twice))[0] == "-", "uid twice")
print(f"   {ask('noise', 300000, binary(account()))[0]} of 300000 changed records still had a hash that can be read")
ask("noise", 20000, many)

# ---- whose bag ----
signed = lambda n: n & (1 << 64) - 1
for uid in (500, 501, 502, 65534, 2**31 - 1):
    check(ask("account", signed(-uid)) == ask("account", -uid & 0xffffffff) == [str(uid)], f"the bag of {uid}")
for bag in (0, 1, 501, signed(-1), signed(-2), signed(-88), signed(-499), 2**31, signed(-2**31), signed(-2**32 - 501), 1 << 32 | -501 & 0xffffffff, 2**63, signed(-2**63)):
    check(ask("account", bag) == ["no"], f"bag {bag:#x}")

# ---- the request ----
me = signed(-501)
check(ask("call", 0, me, 0, 4096, 40, 0) == [OK, "501", "0"] and ask("call", 0, me, 0, 4096, 40, 7) == [OK, "501", "1"], "a request")
check(ask("call", 0, me, 1, 4096, 40, 0)[0] == UNSUPPORTED, "the password before the last change")
most = 4 + 8 + 1024 + 16
for outs, *s in ((1, me, 0, 4096, 40, 0), (0, me, 0, 4096, 40), (0, me, 0, 4096, 40, 0, 0), (0,), (0, 0, 0, 4096, 40, 0), (0, me, 0, 4096, 11, 0), (0, me, 0, 4096, most + 1, 0), (0, me, 0, 4096, 1 << 32 | 40, 0)):
    check(ask("call", outs, *s)[0] == BAD, f"request {outs} {s}")
check(ask("call", 0, me, 0, 4096, 12, 0)[0] == ask("call", 0, me, 0, 4096, most, 0)[0] == OK, "the shortest and the longest")
pad = lambda b: struct.pack("<I", len(b)) + b + bytes(-len(b) % 4)
pack = lambda *items: struct.pack("<I", len(items)) + b"".join(map(pad, items))
handle, to = os.urandom(16), os.urandom(16)
show = lambda *b: [x.hex() or "-" for x in b]
for n in (0, 1, 2, 3, 4, 5, 127, 1023, 1024):
    p = os.urandom(n)
    check(ask("unpack", 0, pack(p, to)) == show(p, to) and ask("unpack", 0, pack(p, b"")) == show(p, b""), f"a password of {n} bytes")
check(ask("unpack", 1, pack(handle, to)) == show(handle, to), "the password in a context")
for what, m in (("1025 bytes", pack(b"x" * 1025, to)), ("one item", pack(pw)), ("three", pack(pw, to, b"")), ("context of 15 bytes", pack(pw, to[:15])), ("of 17", pack(pw, to + b"x")), ("one more word", pack(pw, to) + bytes(4)),
                ("length of 4 GB", struct.pack("<II", 2, 0xffffffff) + bytes(40)), ("length just before it wraps", struct.pack("<II", 2, 0xfffffffd) + bytes(40)),
                ("another number of items than it has", struct.pack("<I", 3) + pack(pw, to)[4:]), ("none", struct.pack("<I", 0) + pack(pw, to)[4:]),
                ("no filling", struct.pack("<II", 2, 0) + struct.pack("<I", 16) + to[:13])):
    check(ask("unpack", 0, m) == ["no"], "request with " + what)
for n in range(len(pack(pw, to))):
    check(ask("unpack", 0, pack(pw, to)[:n]) == ["no"], f"request cut to {n} bytes")
for h in (b"", handle[:15], handle + b"x", pw):
    check(ask("unpack", 1, pack(h, to)) == ["no"], f"a password in a context of {len(h)} bytes")

# ---- the two messages for AppleCredentialManager, field by field ----
bag = os.urandom(16)
credential, data = map(bytes.fromhex, ask("messages", handle, bag, 7))
head = lambda command: b"DRCS" + bytes([command, 0, 0, 2]) + handle
check(credential == head(5) + struct.pack("<8I", 1, 1, 0, 0xffffffff, 0, 0, 0, 28) + struct.pack("<3I", 2, 0, 0) + bag + struct.pack("<I", 1), "add credential: a passphrase")
check(data == head(41) + struct.pack("<IBI", 7, 0, 0), "get data")

# ---- wrong ones in a row ----
s = 10**9
check(ask("wrong", *range(15)) == ["1" * 15], "fifteen are looked at")
check(ask("wrong", *range(14), 14, 15, 14 + 5 * s - 1, 14 + 5 * s, 14 + 5 * s + 1, 14 + 10 * s - 1, 14 + 10 * s) == ["1" * 15 + "00" + "1" + "00" + "1"], "then one every 5 s")
check(ask("wrong", *range(14), "r", *range(14, 29), 30) == ["1" * 14 + "1" * 15 + "0"], "a right one starts again")

driver.stdin.close()
check(driver.wait() == 0, "driver exit")
print(f"ok pure: {checks} checks")

other = b"battery staple"
(build / "me.plist").write_bytes(binary(account()))
(build / "other.plist").write_bytes(binary(account(shadow(entropy=hashlib.pbkdf2_hmac("sha512", other, b"s" * 32, 1000, 128)), uid=["65281"], name=["other"])))
for name, size in (("large", 1 << 20), ("larger", (1 << 20) + 1)):
    picture = os.urandom(size - 2000)
    picture += bytes(size - len(binary(account(jpegphoto=[picture]))))
    (build / (name + ".plist")).write_bytes(binary(account(jpegphoto=[picture])))
    check((build / (name + ".plist")).stat().st_size == size, name)
subprocess.run([str(build / "password-client"), str(build), pw.decode()], check=True)
print("ALL PASSED")

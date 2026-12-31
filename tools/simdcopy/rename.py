# rename.py IN.metallib OUT.metallib: the stand-in names of copies.metal become the real ones, and every function's checksum is made new.
import sys, hashlib, struct
data = bytearray(open(sys.argv[1], 'rb').read())
start, size = struct.unpack_from('<2Q', data, 24 + 6 * 8)
pieces, at = [], start                                  # each function's bitcode has its own checksum in the list before
while at < start + size:
    assert data[at:at + 4] == b'\xde\xc0\x17\x0b', 'no bitcode here'
    long = sum(struct.unpack_from('<2I', data, at + 8)); long = (long + 15) // 16 * 16
    pieces.append((at, long, hashlib.sha256(data[at:at + long]).digest())); at += long
changed = 0
for a, b in ((b'llvm.imdgroup_', b'air.simdgroup_'), (b'llvm.ait_', b'air.wait_')):
    assert len(a) == len(b); i = data.find(a)
    while i >= 0: data[i:i + len(a)] = b; changed += 1; i = data.find(a, i)
for at, long, old in pieces:
    i = data.find(old); assert 0 <= i < start, 'the checksum is not in the list'
    data[i:i + 32] = hashlib.sha256(data[at:at + long]).digest()
open(sys.argv[2], 'wb').write(data); print(len(pieces), 'functions,', changed, 'names changed')

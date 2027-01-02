#!/usr/bin/env python3
"""tools/check-static-keys.py KERNEL [validation_disables]: the kernel's checks that are switched at its start, and whether switching them is safe.

XNU compiles a check as one instruction, a branch to the check or nothing, and rewrites it at the start (osfmk/kern/static_if_common.c).
Refused here: a place that holds something else, a place outside the kernel's code, and a rewrite that does not clean the data cache before
it drops the instruction cache (patches/xnu-12377/0157). Printed: how many places each key has and which keys the given value turns off.
KERNEL is the unstripped one (logs/symbols/kernel-buildN). BACKLOG 246."""
import collections, struct, sys

NOP = 0xd503201f
OFF = {'mach_assert': 0x800, 'lck_rw_debug': 0x800, 'sched_debug_pmc': 0x400, 'sched_debug_preemption_disable': 0x10000,
       'sched_debug_interrupt_disable': 0x10040}        # osfmk/kern/debug.c, kern_feature_override_apply


def read(path):
    with open(path, 'rb') as file:
        data = file.read()
    sections, names, chained, base, at = {}, {}, False, 0, 32
    for _ in range(struct.unpack_from('<I', data, 16)[0]):
        command, length = struct.unpack_from('<II', data, at)
        if command == 2:
            symbols, count, strings, _ = struct.unpack_from('<4I', data, at + 8)
            for n in range(count):
                offset, kind, _, _, value = struct.unpack_from('<IBBHQ', data, symbols + n * 16)
                if not kind & 0xe0 and kind & 0xe:
                    names[data[strings + offset:data.index(b'\0', strings + offset)].decode()] = value
        elif command == 0x80000034:
            chained = True
        elif command == 0x19:
            segment, address = struct.unpack_from('<16sQ', data, at + 8)
            if segment.rstrip(b'\0') == b'__TEXT':
                base = address
            for n in range(struct.unpack_from('<I', data, at + 64)[0]):
                section, owner, *place = struct.unpack_from('<16s16sQQI', data, at + 72 + n * 80)
                sections[section.rstrip(b'\0').decode()] = sections.get(section.rstrip(b'\0').decode()) or place
        at += length
    return data, sections, names, chained, base


def check(path):
    data, sections, names, chained, base = read(path)
    if '__static_if' not in sections or '__text' not in sections:
        raise SystemExit(f'{path}: no switched checks in it')
    (table, size, at), (text, length, code) = sections['__static_if'], sections['__text']
    mask = 0x3fffffff if chained else 0x7ffffffffff
    keys = {(value - (base if chained else 0)) & mask: name[1:-len('_jump_key')] for name, value in names.items() if name.endswith('_jump_key')}
    found, wrong = collections.Counter(), []
    for n in range(0, size, 16):
        delta, target, link = struct.unpack_from('<iiQ', data, at + n)
        key, place = keys.get(link & mask & ~3), table + n + delta
        if key is None:
            wrong.append(f'{place:#x} belongs to no key')
        elif not text <= place < text + length:
            wrong.append(f'{place:#x} ({key}) is not in the kernel\'s code')
        else:
            found[key] += 1
            here = struct.unpack_from('<I', data, code + place - text)[0]
            if here != NOP and here != 0x14000000 | (target >> 2) & 0x3ffffff:
                wrong.append(f'{place:#x} ({key}) holds {here:#010x}, neither a branch to the check nor nothing')
    start = names.get('_ml_static_if_entry_patch')
    steps = []
    for n in range(0, 0x80, 4) if start else []:
        word = struct.unpack_from('<I', data, code + start - text + n)[0]
        steps.append({0xd50b7b20: 'clean', 0xd50b7520: 'drop'}.get(word & ~0x1f) or ('write' if word & 0xffc00000 == 0xb9000000 else ''))
        if word == 0xd65f03c0 or word & 0xfffffbff == 0xd65f0bff:
            break
    steps = [step for step in steps if step]
    if steps != ['write', 'clean', 'drop']:
        wrong.append(f'an instruction is changed by {", ".join(steps) or "nothing known"}, not by write, clean, drop: the old one can stay')
    return found, wrong


if __name__ == '__main__':
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__)
    value = int(sys.argv[2], 0) if len(sys.argv) == 3 else 0x11040      # what package/BootWatchdogPolicy.c builds in
    found, wrong = check(sys.argv[1])
    for key, count in found.most_common():
        bits = OFF.get(key)
        print(f'{count:6} places  {key}' + ('' if bits is None else ': off' if value & bits == bits else ': on') )
    for line in wrong[:20]:
        print('WRONG:', line)
    print(f'{sum(found.values())} places, {len(wrong)} wrong')
    sys.exit(bool(wrong))

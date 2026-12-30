#!/usr/bin/env python3
"""crash-names.py LOG KERNEL [ADDRESS...]: the names behind a crash's addresses

LOG is a fetched log (msgbuf.txt), KERNEL the symbol file of the build that crashed (logs/symbols/kernel-buildN). The lines [stack], [callers] and [panic]
are printed with the functions and data they mean, and any ADDRESS given. The running system keeps the kernel's code and data elsewhere than the symbol
file does, each by its own distance: the line [names] says where one function and one variable lay."""
import bisect, re, subprocess, sys


def symbols(kernel):
    found = []
    for line in subprocess.run(['nm', '-n', kernel], capture_output=True, text=True, check=True).stdout.splitlines():
        part = line.split(None, 2)
        if len(part) == 3 and part[1] not in 'uUaA':
            found.append((int(part[0], 16), part[2].strip()))
    return sorted(found)


def readable(name):
    if not name.startswith('__Z'):
        return name[1:] if name.startswith('_') else name
    return subprocess.run(['c++filt', name], capture_output=True, text=True).stdout.strip()


class Names:
    def __init__(self, found, anchors):
        self.found, self.at = found, [address for address, _ in found]
        where = {name.lstrip('_'): address for address, name in found}
        self.distances = [running - where[name] for name, running in anchors.items() if name in where]     # the code's first

    def of(self, address, data=False):
        lies = address - self.distances[-1 if data else 0]
        n = bisect.bisect_right(self.at, lies) - 1
        if n < 0 or lies > self.at[-1]:
            return None
        return f'{readable(self.found[n][1])}+{lies - self.at[n]:#x}'

    def caller(self, address):
        """Who called, from where the call returns to: behind a call that never returns another function begins."""
        return self.of(address - 4)


def main(arguments):
    if len(arguments) < 2:
        sys.exit(__doc__)
    text = open(arguments[0], errors='replace').read().replace('\0', '')
    marks = re.findall(r'^\[names\] (\w+) ([0-9a-f]+) (\w+) ([0-9a-f]+)$', text, re.M)
    if not marks:
        sys.exit('this log has no line [names]: a build from before 202, or no crash')
    code, where_code, data, where_data = marks[-1]
    names = Names(symbols(arguments[1]), {code: int(where_code, 16), data: int(where_data, 16)})
    if len(names.distances) < 2:
        sys.exit(f'{arguments[1]} has no {code} or no {data}: not the kernel of this log')
    for line in text.splitlines():
        if line.startswith(('[stack] ', '[callers] ')):
            head, _, rest = line.partition(': ') if line.startswith('[stack] ') else ('[callers]', '', line[10:])
            print(head)
            for address in rest.split():
                print(f'    {address}  {names.caller(int(address, 16)) or "?"}')
        elif line.startswith('[panic] '):
            print(line)
            for address in dict.fromkeys(re.findall(r'(?:0x)?(fffffff0[0-9a-f]{8})', line)):
                print(f'    {address}  as code {names.of(int(address, 16))}, as data {names.of(int(address, 16), True)}')
    for address in arguments[2:]:
        print(f'{address}  as code {names.of(int(address, 16))}, as data {names.of(int(address, 16), True)}')


if __name__ == '__main__':
    main(sys.argv[1:])

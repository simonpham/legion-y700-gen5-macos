#!/usr/bin/env python3
"""tools/check-links.py KERNEL [LIBRARY.a ...]: does every name that our kernel parts need exist?

An image build links after about five minutes and only then says "undefined symbol". This asks the same in seconds, right after the parts are compiled: a name
must be in one of the parts or in KERNEL, a kernel with its symbols that was built before (logs/symbols/kernel-buildNN). Without libraries it takes those of
the kernel tree. Names that a part defines itself in several places are the linker's business, not this one's."""
import pathlib, subprocess, sys
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import macos_build
NOT_OURS = {'libNativeAES.a', 'libSoftwareAES.a'}      # their base class is Apple's; UniXNU's build-software-aes-bindings.py names it to the linker
LINKER = {'___dso_handle'}         # the linker makes it
ROOT = pathlib.Path(__file__).resolve().parent.parent
TREE = ROOT / macos_build.OUT / 'tree/build'

def names(path, *flags):
    text = subprocess.run(['nm', *flags, str(path)], capture_output=True, text=True).stdout
    # NAME.ptrauth is a signed pointer to NAME that the compiler asks the linker to make; NAME itself is on the list too
    return {line.split()[-1] for line in text.splitlines() if line.strip() and not line.endswith((':', '.ptrauth'))}

def main():
    if len(sys.argv) < 2: sys.exit(__doc__)
    libraries = [pathlib.Path(p) for p in sys.argv[2:]] or sorted(p for p in TREE.glob('*/lib*.a') if p.name not in NOT_OURS)
    have = names(sys.argv[1], '-Uj')                            # with those the kernel keeps to itself: its own parts were linked before that
    if len(have) < 10000 or not libraries: sys.exit(f'{len(have)} names in the kernel, {len(libraries)} libraries: nothing to compare')
    need = {}
    for library in libraries:
        have |= names(library, '-gUj')
        for name in names(library, '-guj'): need.setdefault(name, library.name)
    missing = sorted((library, name) for name, library in need.items() if name not in have | LINKER)
    for library, name in missing:
        plain = subprocess.run(['c++filt', name], capture_output=True, text=True).stdout.strip()
        c = '_' + plain.split('(')[0]
        print(f'{library}: {plain}' + (f'   (the kernel has {c}: extern "C" is missing)' if name.startswith('__Z') and c in have else ''))
    print(f'{len(libraries)} libraries, {len(need)} names needed, {len(missing)} missing')
    return 1 if missing else 0

sys.exit(main())

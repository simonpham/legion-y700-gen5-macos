# SPDX-License-Identifier: BSD-2-Clause-Patent
"""scripts/baldur_program_pages.py: a program laid out for 4 KiB is found wherever it lies, one for 16 KiB passes; and the desktop tools' and the decoder
plug-in's own builds make the latter."""
import importlib.util
import subprocess
import sys
import tempfile
from pathlib import Path

BOARD = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('pages', BOARD / 'scripts/baldur_program_pages.py')
pages = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(pages)


def refused(*places):
    try:
        pages.check(*places)
    except SystemExit as why:
        return str(why)
    return ''


with tempfile.TemporaryDirectory() as folder:
    work = Path(folder)
    (work / 'one.c').write_text('int shared = 3; const char *const text[] = {"a"}; int main(void) { return shared - 3 + (text[0][0] != 97); }\n')
    for name, extra in (('whole', []), ('small', ['-Wl,-segalign,0x1000'])):
        for arch in ('arm64', 'arm64e'):
            (work / name).mkdir(exist_ok=True)
            subprocess.run(['xcrun', 'clang', '-target', f'{arch}-apple-macos14.0', *extra, str(work / 'one.c'), '-o', str(work / name / arch)], check=True)
        subprocess.run(['xcrun', 'lipo', '-create', str(work / name / 'arm64'), str(work / name / 'arm64e'), '-output', str(work / name / 'both')], check=True)
    (work / 'whole/text').write_text('no program')
    (work / 'whole/Some.class').write_bytes(b'\xca\xfe\xba\xbe\x00\x00\x00\x41' + bytes(64))
    subprocess.run(['xcrun', 'clang', '-target', 'arm64-apple-macos14.0', '-c', str(work / 'one.c'), '-o', str(work / 'whole/one.o')], check=True)
    assert pages.check(work / 'whole') == 4
    for name in ('arm64', 'arm64e', 'both'):
        assert '__DATA' in refused(work / 'small' / name), name
    assert refused(work / 'whole', work / 'small').count('\n') >= 4, 'every wrong segment is named'
    for script in ('scripts/build-baldur-desktop-tools.py', 'package/BaldurVideo/userland/build-service.py'):
        out = work / Path(script).stem
        subprocess.run([sys.executable, str(BOARD / script), '--out', str(out)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print(Path(script).name, pages.check(out), 'programs')
print('program pages: ok')

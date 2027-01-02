#!/usr/bin/env python3
"""tools/check-words.py [KERNEL [METAL_DRIVER]]: does something read every boot word that docs/ and board.toml name?

A switch that nothing reads is worse than none: a test with it measures the unchanged system. gpu-timeline=1 stood in the docs for our GPU
driver, which never looked at it (found 29 December 2026). KERNEL is the unstripped one of the newest build, METAL_DRIVER the one that goes
into the image. Words that macOS reads itself, or that a program puts together from parts, are in ELSEWHERE with their reader."""
import glob, os, re, sys, tomllib
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import macos_build

ELSEWHERE = {
    'gpu-ifpc': "MiaM1ku's port", 'bt_pcie_srs': 'bluetoothd', 'bt-transport-override': 'bluetoothd', '-v': 'macOS', 'window-auto': 'the loader',
    'ml-timeout-sched-preemption': "XNU's MACHINE_TIMEOUT", 'ml-timeout-interrupt-masked': "XNU's MACHINE_TIMEOUT",
    'fb-bgra': 'the Metal plug-in for the picture of the loader', 'baldur-lab-video': 'lab.sh', 'baldur-spotlight': 'tune.sh', 'baldur-s2idle-state': 'only planned (BACKLOG)',
    'boot-progress': 'upstream, no reader left', 'offline-legacy-unit-scale': 'upstream, no reader left', 'acm_fastsim': 'upstream, no reader left',
}
VIDEO = 'baldur-video-'     # BaldurVideo.cpp looks for the rest of the name behind two prefixes


def words_of(docs, board):
    seen = {}
    for path in docs:
        with open(path, encoding='utf-8', errors='replace') as file:
            for number, line in enumerate(file, 1):
                for m in re.finditer(r'`((?:baldur|nm|gpu|iceland-gpu|native|log|wuji|apfs|aks|gop|sheng)-[a-z0-9-]+)=', line):
                    seen.setdefault(m[1], f'{os.path.basename(path)}:{number}')
    target = macos_build.target(board)
    for word in target['payload']['kernel_args'] + target['adt']['chosen']['string']['baldur-boot-args'].split():
        seen.setdefault(word.split('=')[0], 'board.toml')
    return seen


def is_read(word, kernel, metal):
    name = word.encode()
    if b'\0' + name + b'\0' in kernel or name + b'=' in metal:
        return True
    return word.startswith(VIDEO) and b'\0' + word[len(VIDEO):].encode() + b'\0' in kernel


def listens(board):
    """serial=: bit 0 is output, which our kernel log goes through; bit 1 is input. With that XNU looks for a typed character 60 times a second for as long as
    macOS runs (serial_keyboard_poll), on a port that ends inside of the tablet."""
    for word in macos_build.target(board)['payload']['kernel_args']:
        name, _, value = word.partition('=')
        if name == 'serial' and int(value or '0', 0) & 2:
            return f'{word}: bit 1 waits for a keyboard on a port nobody can reach, 60 times a second'
    return ''


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    newest = macos_build.OUT + '/tree/build/xnu/ios-obj/DEVELOPMENT_ARM64_BCM2837/mach.development.bcm2837.unstripped'
    kernel = open(sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, newest), 'rb').read()
    metal = open(sys.argv[2] if len(sys.argv) > 2 else os.path.join(root, 'work/nm213/out/NMAdrenoMetal.bundle/Contents/MacOS/NMAdrenoMetal'), 'rb').read()
    with open(os.path.join(root, 'src/UniXNU-baldur/board.toml'), 'rb') as file:
        board = tomllib.load(file)
    words = words_of(sorted(glob.glob(os.path.join(root, 'docs/*.md'))), board)
    dead = [(w, at) for w, at in sorted(words.items()) if w not in ELSEWHERE and not is_read(w, kernel, metal)]
    for word, at in dead:
        print(f'{word}= ({at}): nothing reads it')
    listening = listens(board)
    if listening:
        print(listening)
    print(f'{len(words)} words, {len(dead)} read by nothing')
    return 1 if dead or listening else 0


if __name__ == '__main__':
    sys.exit(main())

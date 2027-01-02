"""The macOS build everything here is made for, from tools/macos-build.sh: NAME (macos-27.3-26C5035r), BUILD (26C5035r), OUT (its output folder) and DISK (what belongs to
its file on the tablet), both from the repository's top."""
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[1]
NAME, BUILD, OUT, DISK = subprocess.run(['bash', '-c', 'source "$0"; echo $MACOS $MACOS_BUILD $MACOS_OUT $MACOS_DISK', str(ROOT / 'tools/macos-build.sh')],
                                        check=True, capture_output=True, text=True).stdout.split()


def merge(base, over):
    return {**base, **{k: merge(base[k], v) if isinstance(v, dict) and isinstance(base.get(k), dict) else v for k, v in over.items()}}


def target(board, name=NAME):
    """board.toml's table for that macOS, the one it is like underneath (as UniXNU's profiles.py does it)"""
    table = board['os_overrides'][name]
    if 'like' not in table:
        return table
    under = target(board, table['like'])
    return merge(under, {**table, 'remove': under.get('remove', []) + table.get('remove', [])})

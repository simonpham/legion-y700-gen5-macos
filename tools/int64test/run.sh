#!/bin/bash
# tools/int64test/run.sh [SEED]: the 64-bit divisions of our shader compiler (Mesa's nir_lower_int64), carried out on this Mac. About ten seconds.
# NIR_INT64=FILE: another nir_lower_int64.c than the one in work/nm213/mesa, to compare.
set -eu
here=$(cd "$(dirname "$0")" && pwd); L=$here/../../port; cd "${NM_WORK:-$L/work/nm213}"
d=$(mktemp -d "${TMPDIR:-/tmp}/int64test.XXXXXX"); trap 'rm -r "$d"' EXIT
B=build-mesa; eval "$(sed -n '/^MESA_LIBS="/,/"$/p' "$L/tools/build-nm-bundle.sh")"
libs=; for l in $MESA_LIBS; do libs="$libs $B/$l"; done
inc="-Imesa/include -Imesa/src -Imesa/src/compiler/nir -Imesa/src/compiler -I$B/src -I$B/src/compiler/nir -I$B/src/compiler -I$B/include"
# The library's own switches, or the two disagree about how large things are; only its checks (NDEBUG) are on here.
defs=$(sed -n '/^build .*nir_lower_int64.c.o:/,/^$/s/^ ARGS = //p' $B/build.ninja | tr ' ' '\n' | /usr/bin/grep '^-DHAVE_\|^-DUSE_\|^-DENABLE_\|^-DHAS_' | tr '\n' ' ')
[ -n "$defs" ] || { echo "no switches of nir_lower_int64.c in $B/build.ninja"; exit 1; }
# shellcheck disable=SC2086
xcrun clang -target arm64e-apple-macos14.0 -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -std=gnu11 -O2 -w $defs $inc "$here/int64test.c" mesa/src/compiler/nir/nir_validate.c ${NIR_INT64:-} $libs -lz -lc++ -Wl,-dead_strip -o "$d/int64test" 2> "$d/log" || { tail -20 "$d/log"; exit 1; }
"$d/int64test" "$@"

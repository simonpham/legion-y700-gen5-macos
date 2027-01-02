#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Builds and runs kernel_switches.cpp (no tablet, no kernel).
set -eu
here=$(cd "$(dirname "$0")" && pwd); package=$(cd "$here/../.." && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/baldur-switches.XXXXXX"); trap 'rm -rf "$out"' EXIT
for h in IOKit/IOKitKeysPrivate.h IOKit/IOLib.h IOKit/IOUserClient.h pexpert/pexpert.h sys/sysctl.h; do
    mkdir -p "$out/kernel/$(dirname $h)"; echo '#include "mock_kernel.h"' > "$out/kernel/$h"
done
xcrun clang++ -std=c++20 -O1 -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover=all -Dsysctlbyname=no_sysctl -include "$here/no_sysctl.h" \
    -I"$out/kernel" -I"$package/BaldurTorch/tests" -o "$out/test" "$here/kernel_switches.cpp"
# publish(oid, "NAME", handler, "what", Who::Screen) may run over two lines
# in whichever file has one
names=$(find "$package" \( -name '*.cpp' -o -name '*.inc' \) -not -path '*/tests/*' -exec grep -l 'Who::Screen' {} + | sort | tr '\n' '\0' | xargs -0 cat |
    tr '\n' ' ' | grep -o 'baldur_switch::publish([^;]*;' | grep 'Who::Screen' | sed -E 's/^[^"]*"([a-z0-9_]+)".*/\1/')
"$out/test" $names

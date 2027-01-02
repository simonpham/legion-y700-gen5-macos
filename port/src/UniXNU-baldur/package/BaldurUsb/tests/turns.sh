#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Builds and runs turns.cpp: BaldurUsb.cpp itself, its hardware classes replaced (no tablet, no kernel).
set -eu
here=$(cd "$(dirname "$0")" && pwd); package=$(cd "$here/../.." && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/baldur-turns.XXXXXX"); trap 'rm -rf "$out"' EXIT
mkdir -p "$out/package/BaldurUsb" "$out/package/BaldurPlatform" "$out/package/BaldurQcom" "$out/kernel"
cp "$package"/BaldurUsb/BaldurUsb{.cpp,Role.h,Plugs.h,Ports.h,Io.h,Board.h,Host.h,DeviceRun.h} "$here"/turns{.cpp,_kernel.h} "$out/package/BaldurUsb/"
cp "$package/BaldurQcom/PlainIo.h" "$out/package/BaldurQcom/"
for h in BaldurUsb/BaldurUsb{Core,Rails,Smmu}.h BaldurPlatform/BaldurSwitch.h; do echo '#include "turns_kernel.h"' > "$out/package/$h"; done
for h in IOKit/{IOBufferMemoryDescriptor,IOLib,IOMessage,pwr_mgt/RootDomain}.h kern/{clock,thread}.h pexpert/pexpert.h; do
    mkdir -p "$out/kernel/$(dirname "$h")"; echo '#include "turns_kernel.h"' > "$out/kernel/$h"
done
xcrun clang++ -std=c++20 -O1 -Wall -Wextra -Wno-unused-function -Wno-missing-field-initializers -fsanitize=undefined -fno-sanitize-recover=all -DBALDUR_USB_MODEL \
    -I"$out/kernel" -I"$out/package/BaldurUsb" -o "$out/test" "$out/package/BaldurUsb/turns.cpp"
"$out/test" "$@"

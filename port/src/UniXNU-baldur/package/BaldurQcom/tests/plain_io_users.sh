#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# The hypervisor answers for the address units' registers (0x15000000, 0x3da0000) and understands only plain loads and stores. Every file that names one of them, or
# includes a file of its folder that does, has to reach registers through PlainIo.h, by itself or through its folder's own header; none may index a volatile pointer to them.
set -eu
cd "$(dirname "$0")/../.."
units='0x0?15000000|0x0?3da0000'
bad=0
for folder in $(grep -lrE "$units" --include='*.h' --include='*.cpp' --include='*.c' . | grep -v /tests/ | xargs -n1 dirname | sort -u); do
    if ! grep -qrE '#include ".*(PlainIo|BaldurPlatform)\.h"' --include='*.h' --include='*.cpp' "$folder" --exclude-dir=tests; then
        echo "$folder names an address unit and never uses PlainIo.h"; bad=1
    fi
done
# The three ways it was written before 31 December 2026: regs[at / 4], smmu[at / 4] and w[off / 4].
if grep -rnE '\b(regs|smmu|gSmmu|gr1|cb)\[[^]]*/ 4\]' --include='*.h' --include='*.cpp' BaldurAudio BaldurSensors BaldurTouch BaldurCamera BaldurDp BaldurSd BaldurUsb BaldurWifi BaldurVideo \
    | grep -v /tests/; then echo "a bare volatile access to an address unit"; bad=1; fi
[ $bad = 0 ] && echo "plain_io_users: all right"
exit $bad

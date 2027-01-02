// SPDX-License-Identifier: BSD-2-Clause-Patent
// 32.32 fixed point as AppleM2ScalerCSCDriver multiplies it for IOMobileGraphicsFamily's colour matrices: rounded towards zero (BaldurMirror.inc).
#pragma once
#include <stdint.h>

struct Fx64_t {
    int64_t value;
    Fx64_t multiply(Fx64_t) const;
};
__attribute__((used)) Fx64_t Fx64_t::multiply(Fx64_t by) const {return {int64_t(__int128(value)*by.value/(__int128(1)<<32))};}

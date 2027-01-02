#pragma once
#include <cstdint>
extern uint64_t g_ticks;                                 // 24 MHz, goes on while the tablet sleeps
inline uint64_t mach_continuous_time() { return g_ticks; }
inline void absolutetime_to_nanoseconds(uint64_t t, uint64_t *ns) { *ns = t * 125 / 3; }

// SPDX-License-Identifier: BSD-2-Clause-Patent
// PanicRecord.h with a power cut after every step: as soon as the header names the text, its end is there; without a cut all of it is, each block once.
// And in two parts, as BootLog.c writes it: the message first, then more is asked and may stand still for ever, then all of it.
#include "../package/PanicRecord.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned wrong;
#define CHECK(x) do if (!(x)) { ++wrong; printf("line %d: %s (bytes %u, cut %d)\n", __LINE__, #x, bytes, cut); } while (0)

enum { First = 1, Area = 256 };
static uint8_t medium[(First + Area) * PanicBlock], text[Area * PanicBlock], header[PanicBlock], times[First + Area];
static int steps, cut, outside, unsynced;
static int write_(uint64_t first, uint32_t blocks, const void *from)
{
    if (first + blocks > First + Area) { ++outside; return 0; }
    if (steps++ >= cut) return 0;
    memcpy(medium + first * PanicBlock, from, (size_t)blocks * PanicBlock);
    for (uint32_t i = 0; i < blocks; ++i) ++times[first + i];
    unsynced = 1;
    return 1;
}
static int sync_(void) { if (steps < cut) unsynced = 0; return 1; }

int main(void)
{
    const struct panic_medium m = {write_, sync_};
    for (uint32_t i = 0; i < sizeof text; ++i) text[i] = (uint8_t)(1 + (i * 2654435761u >> 24) % 254);
    memset(header, 0xab, sizeof header);
    const uint32_t sizes[] = {0, 1, 4095, 4096, 4097, 131072, 131073, 534720, 906308, Area * PanicBlock};
    for (unsigned s = 0; s < sizeof sizes / sizeof *sizes; ++s) {
        const uint32_t bytes = sizes[s], end = bytes < 98304 ? bytes : 98304;
        cut = 1 << 30, steps = 0;
        panic_record(&m, text, bytes, First, header);
        const int all = steps;
        CHECK(all <= 2 + Area / PanicPiece);
        for (cut = 0; cut <= all + 1; ++cut) {
            memset(medium, 0, sizeof medium), memset(times, 0, sizeof times), steps = 0, unsynced = 0;
            panic_record(&m, text, bytes, First, header);
            if (medium[0]) CHECK(!memcmp(medium + First * PanicBlock + bytes - end, text + bytes - end, end));   // named, so its end is there
            CHECK(cut < 2 || medium[0]);                                                                          // named after two steps at the latest
            if (cut <= all) continue;
            CHECK(!memcmp(medium + First * PanicBlock, text, bytes) && !memcmp(medium, header, PanicBlock) && !unsynced);
            for (unsigned b = 0; b < First + Area; ++b) CHECK(times[b] == (!b || b - First < (bytes + PanicBlock - 1) / PanicBlock));
        }
    }
    static uint8_t later[PanicBlock];
    memset(later, 0xcd, sizeof later);
    const uint32_t grown[][2] = {{1, 300}, {4000, 5000}, {130000, 132000}, {534720, 590000}, {906308, 960000}, {900000, 900000}};
    for (unsigned s = 0; s < sizeof grown / sizeof *grown; ++s) {
        const uint32_t bytes = grown[s][0], end = bytes < 98304 ? bytes : 98304, all = grown[s][1];
        for (int second = 0; second < 2; ++second)
            for (cut = 0; cut < (second ? 40 : 1); ++cut) {
                const int stop = cut;
                memset(medium, 0, sizeof medium), steps = 0, cut = 1 << 30;
                panic_record_first(&m, text, bytes, First, header);
                CHECK(steps == 2 && !unsynced);
                if (second) steps = 0, cut = stop, panic_record(&m, text, all, First, later);
                cut = stop;
                CHECK(medium[0] == 0xab || medium[0] == 0xcd);                                                        // whatever comes after it, it is named
                CHECK(!memcmp(medium + First * PanicBlock + bytes - end, text + bytes - end, end));                   // and the message is there
                if (medium[0] == 0xcd) CHECK(!memcmp(medium + First * PanicBlock + bytes, text + bytes, all - bytes));
            }
    }
    const uint32_t bytes = 0;
    CHECK(!outside);
    printf(wrong ? "panic record: %u wrong\n" : "panic record: ok\n", wrong);
    return wrong != 0;
}

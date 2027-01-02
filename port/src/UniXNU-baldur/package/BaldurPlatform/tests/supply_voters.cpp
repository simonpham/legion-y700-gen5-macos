// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "../SupplyVoters.h"
using namespace baldur_voters;
static unsigned checks, bad;
#define CHECK(what) (++checks, (what) ? (void)0 : (void)(++bad, printf("line %d: %s\n", __LINE__, #what)))
static void byte(uint32_t *words, unsigned n, uint32_t value) { words[n / 4] |= value << (8 * (n % 4)); }
int main()
{
    char text[400];
    uint32_t stats[kWords] = {};
    { Text out(text, sizeof text); CHECK(!whoCx(stats, out) && !whoMemory(stats, out)); }                      // no table there
    stats[0xb8 / 4] = kMagic, stats[0xbc / 4] = 3;
    const uint32_t at = answerAt(stats);
    CHECK(at == (0xb8 + 8 + 16 * 3) / 4);
    byte(stats + at, 2, 6), byte(stats + at, 15, 254), byte(stats + at, 25, 3), byte(stats + at + 7, 13, 4), stats[at + 7 + 4] = 6;
    { Text out(text, sizeof text); CHECK(whoCx(stats, out) && !strcmp(text, "the main supply stands at 6; asked for by WE=6 SOCCP=3 inside13=4")); }
    for (unsigned n = 0; n < kVoters; ++n) stats[at + n] = n == 1 ? kAbsent : n == 3 ? kInvalid : 0;
    stats[at + 2] = 5u << 14 | 7;
    { Text out(text, sizeof text); CHECK(whoMemory(stats, out) && !strcmp(text, "the memory is asked for by WE=5/7")); }
    stats[0xbc / 4] = 21;
    CHECK(!answerAt(stats));

    uint32_t words[kWords] = {};
    { Text out(text, sizeof text); CHECK(!record(words, out)); }
    words[0] = 0xcc | 20u << 8, words[1] = 5u << 24 | 1000;
    for (unsigned l = 0; l < 6; ++l) {
        uint32_t *const look = words + 2 + 8 * l;
        look[0] = 100 + l;
        byte(look + 1, 5, 5), byte(look + 1, 2, l < 3 ? 5 : 0);      // the audio DSP always, the cores until they sleep
        if (l == 4) byte(look + 1, 25, 2);                          // the charger's processor for two seconds
    }
    { Text out(text, sizeof text); CHECK(record(words, out) && !strcmp(text, "the main supply, 30 looks, one every 1000 ms: always held by AUDIO; now and then WE (15) SOCCP (2)")); }
    uint32_t full[kWords];                                          // a length that lies does not lead past the end
    for (uint32_t &w : full) w = 0x01010101;
    full[0] = 0xcc | 255u << 8;
    { Text out(text, sizeof text); CHECK(record(full, out) && strstr(text, " 31 looks")); }
    // As read on the tablet on 31 December 2026, the last two rows of a sleep: nobody of the drivers, but the crystal is still held.
    const uint32_t chip[kWords] = {0x00001faa, 0x050003e8, 0xe8ffd41b, 0x05010505, 0x05010100, 0x00000100, 0, 0, 0x05000000, 0x00050000,
                                   0xeeb8b67b, 0x05000505, 0x05000000, 0, 0, 0, 0x05000000, 0x00050000};
    { Text out(text, sizeof text);
      CHECK(record(chip, out) && !strcmp(text, "the whole chip, 10 looks, one every 1000 ms: always held by TZ L3 HYP AOP PCIE-CESTA DDR-AUX; now and then WE (1) AUDIO (1) AUDIO-CESTA (1) GPU (1)")); }
    char little[8];
    { Text out(little, sizeof little); CHECK(record(words, out) && strlen(little) == 7); }
    CHECK(strlen(kWatchChip) < 96 && strlen(kWatchOff) < 96);
    CHECK(!strcmp(leave("cx stays"), "{class: cx_mol, res: cx, val: mol}") && !strcmp(leave("cx goes"), "{class: cx_mol, res: cx, val: off}") && !leave("memory stays"));
    CHECK(!strcmp(leave("aop stays"), "{class: aoss_slp, res: sleep, val: disable}") && !leave("cx") && !leave("") && !leave("everything stays"));
    for (const Leave &l : kLeave) CHECK(strlen(l.text) < 96);            // the mailbox takes 96 bytes
    printf("supply_voters: %u checks, %u bad\n", checks, bad);
    return bad != 0;
}

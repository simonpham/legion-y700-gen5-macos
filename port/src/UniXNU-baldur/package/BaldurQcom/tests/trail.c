/* SPDX-License-Identifier: BSD-2-Clause-Patent */
#include "Trail.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>
static unsigned wrong;
#define CHECK(x) do if (!(x)) { ++wrong; printf("line %d: %s\n", __LINE__, #x); } while (0)
static uint64_t now(void) { uint64_t v; __asm__ volatile("mrs %0, cntvct_el0" : "=r"(v)); return v; }
static uint64_t hz(void) { uint64_t v; __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(v)); return v; }

/* a stack of 64 words at 0x1000 */
static uint64_t stack[64];
static unsigned reads;
static int look(uint64_t from, uint64_t to[2])
{
    ++reads;
    if (from < 0x1000 || from + 16 > 0x1000 + sizeof stack) return 0;
    memcpy(to, (const char *)stack + (from - 0x1000), 16);
    return 1;
}
static void record(unsigned at, uint64_t next, uint64_t lr) { stack[at / 8] = next; stack[at / 8 + 1] = lr; }

/* core 0 hangs in the decoder's interrupt, 1 is done with a timer, 2 never took one, 3 never started, 4 has just taken one */
static int cores(unsigned core, uint32_t *number, uint64_t *entered, uint64_t *left)
{
    static const struct { int there; uint32_t number; uint64_t entered, left; } is[5] = {
        {1, 206, 888000, 887000}, {1, 27, 996000, 997000}, {1, 0, 0, 0}, {0, 0, 0, 0}, {1, 0x2a, 1000001, 999000}};
    if (core >= 5 || !is[core].there) return 0;
    *number = is[core].number, *entered = is[core].entered, *left = is[core].left;
    return 1;
}
static int nobody(unsigned core, uint32_t *number, uint64_t *entered, uint64_t *left) { (void)core, (void)number, (void)entered, (void)left; return 0; }
static int longest(unsigned core, uint32_t *number, uint64_t *entered, uint64_t *left) { (void)core; *number = ~0u, *entered = 1, *left = 0; return 1; }

static int core;
int cpu_number(void) { return core; }

int main(void)
{
    static char out[40000];
    CHECK(baldur_trail_text(now(), hz(), out, sizeof out) == 0 && !out[0]);

    baldur_trail("video stage", 13, 0);
    baldur_trail("memory rung", 9, 0x60001234);
    size_t n = baldur_trail_text(now(), hz(), out, sizeof out);
    CHECK(n == strlen(out));
    CHECK(!strcmp(out, "[last] -0ms video stage d 0\n[last] -0ms memory rung 9 60001234\n"));
    baldur_trail_text(now() + 57 * (hz() / 1000), hz(), out, sizeof out);
    CHECK(!strncmp(out, "[last] -57ms video stage d 0\n", 29));
    CHECK(baldur_trail_text(0, hz(), out, sizeof out) && !strncmp(out, "[last] -0ms ", 12));   /* a clock behind the step's */

    /* more steps than there is room for: the newest 256, in order */
    for (unsigned i = 0; i < 1000; ++i) baldur_trail("step", i, ~0ull);
    n = baldur_trail_text(now(), hz(), out, sizeof out);
    unsigned lines = 0, expected = 1000 - BALDUR_TRAIL_STEPS;
    for (char *at = out, *end; (end = strchr(at, '\n')); at = end + 1, ++lines, ++expected) {
        unsigned ms, i;
        unsigned long long b;
        CHECK(sscanf(at, "[last] -%ums step %x %llx", &ms, &i, &b) == 3 && i == expected && b == ~0ull);
    }
    CHECK(lines == BALDUR_TRAIL_STEPS && n == strlen(out));

    /* little room: whole lines, the newest ones, never past the end */
    for (size_t cap = 0; cap < 400; ++cap) {
        memset(out, '#', sizeof out);
        n = baldur_trail_text(now(), hz(), out, cap);
        CHECK(out[cap] == '#' && (!cap || (n < cap && !out[n])));
        CHECK(!n || (!strncmp(out, "[last] ", 7) && out[n - 1] == '\n' && strstr(out, "step 3e7 ffffffffffffffff\n") == out + n - 26));
    }
    /* a text that is too long is cut, the line still ends */
    baldur_trail("a text of more than forty-eight letters, which nobody should write", ~0ull, ~0ull);
    n = baldur_trail_text(~0ull, 1000, out, sizeof out);
    CHECK(n && out[n - 1] == '\n' && strstr(out, "a text of more than forty-eight letters, which n ffffffffffffffff ffffffffffffffff\n"));

    /* the callers */
    record(0x20, 0x1060, 0xfffffff00a000001);
    record(0x60, 0x10a0, 0xfffffff00a000002);
    record(0xa0, 0, 0xfffffff00a000003);
    n = baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(n == strlen(out) && !strcmp(out, "[callers] fffffff00a000001 fffffff00a000002 fffffff00a000003\n"));
    record(0x60, 0x10a0, 0x2bd3fff00a000002);                          /* a signed return address: bit 55 says which half, the signature lies below and above it */
    baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(!strcmp(out, "[callers] fffffff00a000001 fffffff00a000002 fffffff00a000003\n"));
    record(0x60, 0x10a0, 0xc387b5b00bccc610);                          /* as it stood in log 29: the signature begins at bit 38, not at 47 */
    baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(!strcmp(out, "[callers] fffffff00a000001 fffffff00bccc610 fffffff00a000003\n"));
    record(0x60, 0x10a0, 0x0000001012345678);                          /* bit 55 clear: a program's address stays as it is */
    baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(strstr(out, "fffffff00a000001 1012345678 "));
    record(0x60, 0x10a0, 0xfffffff00a000002);
    record(0xa0, 0x1060, 0xfffffff00a000003);                          /* a ring: ends, does not go round */
    reads = 0;
    baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(reads == 3 && !strcmp(out, "[callers] fffffff00a000001 fffffff00a000002 fffffff00a000003\n"));
    record(0xa0, 0x1000 + 0x20000, 0xfffffff00a000003);                /* far away: another stack or garbage */
    reads = 0;
    baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(reads == 3);
    record(0x20, 0x1020, 0xfffffff00a000001);                          /* a record that names itself */
    reads = 0;
    baldur_trail_callers(0x1020, look, out, sizeof out);
    CHECK(reads == 1 && !strcmp(out, "[callers] fffffff00a000001\n"));
    CHECK(baldur_trail_callers(0x5000, look, out, sizeof out) == 0 && !out[0]);     /* not readable */
    CHECK(baldur_trail_callers(0x1021, look, out, sizeof out) == 0 && !out[0]);     /* not aligned */
    CHECK(baldur_trail_callers(0, look, out, sizeof out) == 0 && !out[0]);
    for (unsigned i = 0; i < 31; ++i) record(16 * i, 0x1000 + 16 * (i + 1), 0xfffffff00a000000 + i);
    baldur_trail_callers(0x1000, look, out, sizeof out);                /* deep: 24 are enough */
    CHECK(strstr(out, "fffffff00a000017\n") && !strstr(out, "fffffff00a000018"));
    for (size_t cap = 0; cap < 200; ++cap) {
        memset(out, '#', sizeof out);
        n = baldur_trail_callers(0x1000, look, out, cap);
        CHECK(out[cap] == '#' && (!cap || n < cap));
    }
    /* a stack: the interrupt's first frame at the top names one of the interrupted thread, the rest follow down to 0x1080 */
    memset(stack, 0, sizeof stack);
    record(0x1f0, 0xffffffe000400100, 0);
    record(0x180, 0x11f0, 0xfffffff00a000004);
    record(0x120, 0x1180, 0xc387b5b00bccc610);
    record(0x80, 0x1120, 0xfffffff00a000008);
    n = baldur_trail_stack("core 1", 0x1000, stack, 64, out, sizeof out);
    CHECK(n == strlen(out) && !strcmp(out, "[stack] core 1: fffffff00a000008 fffffff00bccc610 fffffff00a000004\n"));
    record(0x1f0, 0, 0xfffffff00a000010);                              /* a thread's: the oldest has a caller of its own */
    baldur_trail_stack("core 1", 0x1000, stack, 64, out, sizeof out);
    CHECK(!strcmp(out, "[stack] core 1: fffffff00a000008 fffffff00bccc610 fffffff00a000004 fffffff00a000010\n"));
    record(0x40, 0x1120, 0xfffffff00a0000b8);                 /* left behind by a function that has returned: further down than the one that runs */
    record(0x20, 0x1180, 0xfffffff00a0000bc);
    record(0x60, 0x1090, 0xfffffff00a0000bc);                          /* a short chain of its own, of an earlier call */
    record(0x90, 0xffffffe000400200, 0);
    baldur_trail_stack("core 1", 0x1000, stack, 64, out, sizeof out);
    CHECK(!strcmp(out, "[stack] core 1: fffffff00a000008 fffffff00bccc610 fffffff00a000004 fffffff00a000010\n"));
    record(0x80, 0x1120, 0xfffffff431b859e0);                          /* on the heap: no code, so no frame; the next below counts */
    record(0x40, 0x1120, 0xfffffff00a00000c);
    baldur_trail_stack("core 1", 0x1000, stack, 64, out, sizeof out);
    CHECK(!strcmp(out, "[stack] core 1: fffffff00a00000c fffffff00bccc610 fffffff00a000004 fffffff00a000010\n"));
    for (size_t cap = 0; cap < 200; ++cap) {                            /* little room: whole addresses, the newest ones */
        memset(out, '#', sizeof out);
        n = baldur_trail_stack("core 1", 0x1000, stack, 64, out, cap);
        CHECK(out[cap] == '#' && (!cap || (n < cap && !out[n])) && (!n || out[n - 1] == '\n'));
        CHECK(cap < 40 || strstr(out, "[stack] core 1: fffffff00a00000c") == out);
    }
    memset(stack, 0, sizeof stack);
    CHECK(baldur_trail_stack("core 1", 0x1000, stack, 64, out, sizeof out) == 0 && !out[0]);
    CHECK(baldur_trail_stack("core 1", 0x1000, stack, 0, out, sizeof out) == 0 && !out[0]);
    for (unsigned i = 0; i < 63; i += 2) stack[i] = 0x1000 + 8 * (i + 2), stack[i + 1] = 0xfffffff00a000000 + 4 * i;      /* deep: the 28 next to the oldest */
    baldur_trail_stack("a name of more than forty-eight letters, which is cut", 0x1000, stack, 64, out, sizeof out);
    CHECK(strstr(out, " fffffff00a0000f8\n") && strstr(out, "which i: fffffff00a000018 "));

    /* the cores */
    n = baldur_trail_cores(cores, 8, 1000000, 1000000, out, sizeof out);
    CHECK(n == strlen(out) && !strcmp(out, "[cores] 0 in ce for 112ms, 1 left 1b 3ms ago, 2 none yet, 4 in 2a for 0ms\n"));
    CHECK(baldur_trail_cores(nobody, 8, 1000000, 1000000, out, sizeof out) == 0 && !out[0]);
    n = baldur_trail_cores(longest, 32, ~0ull, 1, out, sizeof out);
    CHECK(n == strlen(out) && strstr(out, "31 in ffffffff for 18446744073709551614ms\n"));
    for (size_t cap = 0; cap < 200; ++cap) {                            /* little room: whole cores only */
        memset(out, '#', sizeof out);
        n = baldur_trail_cores(cores, 8, 1000000, 1000000, out, cap);
        CHECK(out[cap] == '#' && (!cap || (n < cap && !out[n])) && (!n || out[n - 1] == '\n'));
    }
    /* the registers: core 6 waits for the Wi-Fi chip, 5 has had its answer, 2 waits for the decoder; the others never went for one */
    CHECK(baldur_trail_registers(now(), hz(), out, sizeof out) == 0 && !out[0] && !baldur_register_wait("", 0, ~0ull));
    core = 5;
    struct baldur_register *mark = baldur_register_in("display", 0x9e10e18);
    core = 3;                                                           /* moved to another core in between: the mark stays where it was set */
    baldur_register_out(mark, 0x9e10e18);
    core = 6, mark = baldur_register_in("wifi", 0x402013a8);
    core = 2, baldur_register_in("video", 0x20b000c);
    const uint64_t later = now() + 223 * (hz() / 1000);
    n = baldur_trail_registers(later, hz(), out, sizeof out);
    CHECK(n == strlen(out) && !strcmp(out, "[registers] 2 in video 20b000c for 223ms, 5 left display 9e10e18 223ms ago, 6 in wifi 402013a8 for 223ms\n"));
    usleep(30000);                                                      /* the wait is measured with the marks' own clock */
    const uint64_t waited = baldur_register_wait("vid", 20, 2000);
    CHECK(waited >= 30 && waited < 2000 && baldur_register_wait("", 20, 2000) >= waited && !baldur_register_wait("", 2000, ~0ull));
    CHECK(!baldur_register_wait("", 1, 20) && !baldur_register_wait("video chip", 1, 2000) && !baldur_register_wait("display", 1, 2000));      /* 1 to 20: these two wait longer */
    core = 6, baldur_register_out(baldur_firmware_in("psci", 4), 4);     /* the firmware's own list, none of the registers' */
    core = 3, baldur_firmware_in("psci", 4);
    n = baldur_trail_firmware(later, hz(), out, sizeof out);
    CHECK(n == strlen(out) && !strncmp(out, "[firmware] 3 in psci 4 for 1", 28) && strstr(out, ", 6 left psci 4 "));
    CHECK(!baldur_register_wait("psci", 0, ~0ull));
    core = 6, baldur_register_in("wifi", 0x40201000);                   /* another thread on that core: the first one's answer does not end this wait */
    baldur_register_out(mark, 0x402013a8);
    baldur_trail_registers(now(), hz(), out, sizeof out);
    CHECK(strstr(out, "6 in wifi 40201000 for 0ms"));
    core = 70, baldur_register_in("a name of more than sixteen letters", ~0ull);   /* never outside */
    baldur_trail_registers(~0ull, 1, out, sizeof out);
    CHECK(strstr(out, "6 in a name of more t ffffffffffffffff for "));
    for (size_t cap = 0; cap < 300; ++cap) {
        memset(out, '#', sizeof out);
        n = baldur_trail_registers(later, hz(), out, cap);
        CHECK(out[cap] == '#' && (!cap || (n < cap && !out[n])) && (!n || out[n - 1] == '\n'));
    }
    printf(wrong ? "trail: %u wrong\n" : "trail: ok\n", wrong);
    return wrong != 0;
}

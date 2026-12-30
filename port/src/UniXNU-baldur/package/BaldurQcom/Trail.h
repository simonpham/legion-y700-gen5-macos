/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* What the drivers did last, for the log of a panic. A line of the log costs time, goes through an allowance and may be left out; these are three words in
 * memory, always kept, and the panic writes them down. For steps that touch what others share: supplies, buses, a processor's start. Not for things that
 * happen more than a hundred times a second: the last 256 steps are kept.
 * BootLog.c takes both texts at a panic. Trail.c has no lock and never waits, so every context may leave a step, interrupts too. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define BALDUR_TRAIL_STEPS 256u                         /* a power of two */

/* WHAT has to be a string constant; the two numbers are written as hex. */
void baldur_trail(const char *what, uint64_t a, uint64_t b);
/* The steps, oldest first, one per line with the milliseconds before NOW. Returns the bytes written, without the closing zero; what does not fit is left out
 * at the old end. */
size_t baldur_trail_text(uint64_t now, uint64_t ticks_a_second, char *out, size_t cap);

/* The callers of the code that failed: follows the frame records from FP on. READ copies 16 bytes from an address that may be anything and says whether it
 * could. Ends at the first record that is not above the one before, further than 64 KiB away, not aligned or not readable. Returns the bytes written. */
size_t baldur_trail_callers(uint64_t fp, int (*read)(uint64_t from, uint64_t to[2]), char *out, size_t cap);

/* The callers of a core that did not fail, from a copy of its stack: nobody knows where its last frame is, but every chain ends at the top. So it is followed
 * from there down: the caller's frame is known, the record that names it is the next. STACK has COUNT words and lay at LOW (16 bytes aligned). Newest first,
 * "[stack] WHO: a b c". What a function that has returned left behind can stand in front: the first one or two may be old. Nothing found: nothing written. */
size_t baldur_trail_stack(const char *who, uint64_t low, const uint64_t *stack, size_t count, char *out, size_t cap);

/* What each core did with its last interrupt: "[cores] 0 in ce for 112ms, 1 left 1b 3ms ago, ...", the interrupts' numbers in hex. A core that is in one for
 * long hangs in its handler, whoever failed. TAKEN(core, number, when it came, when the core was done) says 0 for a core that never started. */
size_t baldur_trail_cores(int (*taken)(unsigned core, uint32_t *number, uint64_t *entered, uint64_t *left), unsigned cores, uint64_t now, uint64_t ticks_a_second,
                          char *out, size_t cap);

/* Which register each core went for last and whether the answer came. A device whose clock, link or bus stands still leaves the core waiting for good, and with
 * it everybody who shares the bus; whoever fails first is seldom the one to blame. "[registers] 5 left display 9e10e18 3ms ago, 6 in wifi 402013a8 for 223ms".
 * WHO is a string constant. One word per core, the last access counts. */
struct baldur_register { const char *volatile who; volatile uint64_t where, entered, left; };
struct baldur_register *baldur_register_in(const char *who, uint64_t where);
void baldur_register_out(struct baldur_register *mark, uint64_t where);
size_t baldur_trail_registers(uint64_t now, uint64_t ticks_a_second, char *out, size_t cap);
/* The longest wait at this moment, in milliseconds, among those whose WHO begins so ("" all); 0 when none lasts from LEAST to MOST: longer ones are marks
 * that were left behind. It takes the time itself: mach_absolute_time() is another clock, 11 s apart on this tablet (log 36). */
uint64_t baldur_register_wait(const char *who, uint64_t least, uint64_t most);
/* The same for calls into the firmware below the kernel (hypervisor, secure world): a core that does not come back from one takes no interrupt either.
 * End it with baldur_register_out. "[firmware] 0 left psci 4 2ms ago, 6 in psci 4 for 6523ms". */
struct baldur_register *baldur_firmware_in(const char *who, uint64_t what);
size_t baldur_trail_firmware(uint64_t now, uint64_t ticks_a_second, char *out, size_t cap);

#ifdef __cplusplus
}
#endif

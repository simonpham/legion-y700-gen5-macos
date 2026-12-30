/* SPDX-License-Identifier: BSD-2-Clause-Patent */
#include "Trail.h"

struct step { const char *volatile what; volatile uint64_t at, a, b; };
static struct step steps[BALDUR_TRAIL_STEPS];
static volatile uint32_t next;

static uint64_t ticks(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, cntvct_el0" : "=r"(v));
    return v;
}

void baldur_trail(const char *what, uint64_t a, uint64_t b)
{
    struct step *s = &steps[__atomic_fetch_add(&next, 1u, __ATOMIC_RELAXED) % BALDUR_TRAIL_STEPS];
    __atomic_store_n(&s->what, (const char *)0, __ATOMIC_RELEASE);     /* a panic in the middle finds no step here rather than half of two */
    s->at = ticks();
    s->a = a;
    s->b = b;
    __atomic_store_n(&s->what, what, __ATOMIC_RELEASE);
}

static size_t text(char *out, const char *s)
{
    size_t n = 0;
    while (s[n] && n < 48) out[n] = s[n], ++n;
    return n;
}
static size_t hex(char *out, uint64_t v)
{
    size_t n = 1;
    while (n < 16 && v >> (4 * n)) ++n;
    for (size_t i = 0; i < n; ++i) out[i] = "0123456789abcdef"[v >> (4 * (n - 1 - i)) & 15];
    return n;
}
static size_t decimal(char *out, uint64_t v)
{
    char back[20];
    size_t n = 0;
    do back[n++] = (char)('0' + v % 10); while (v /= 10);
    for (size_t i = 0; i < n; ++i) out[i] = back[n - 1 - i];
    return n;
}

enum { LINE = 7 + 20 + 4 + 48 + 2 * 17 + 1 };                          /* the longest line */

static size_t line(const struct step *s, const char *what, uint64_t now, uint64_t hz, char *out)
{
    const uint64_t at = s->at, thousandths = now > at ? (now - at) / (hz / 1000 ? hz / 1000 : 1) : 0;
    size_t n = text(out, "[last] ");
    out[n++] = '-';
    n += decimal(out + n, thousandths);
    n += text(out + n, "ms ");
    n += text(out + n, what);
    out[n++] = ' ';
    n += hex(out + n, s->a);
    out[n++] = ' ';
    n += hex(out + n, s->b);
    out[n++] = '\n';
    return n;
}

size_t baldur_trail_text(uint64_t now, uint64_t hz, char *out, size_t cap)
{
    const uint32_t end = __atomic_load_n(&next, __ATOMIC_ACQUIRE);
    const uint32_t have = end < BALDUR_TRAIL_STEPS ? end : BALDUR_TRAIL_STEPS;
    char one[LINE];
    size_t room = cap ? cap - 1 : 0, used = 0;
    uint32_t first = end;                                               /* back from the newest for as long as it fits */
    for (uint32_t i = 1; i <= have; ++i) {
        const struct step *s = &steps[(end - i) % BALDUR_TRAIL_STEPS];
        const char *what = __atomic_load_n(&s->what, __ATOMIC_ACQUIRE);
        const size_t n = what ? line(s, what, now, hz, one) : 0;
        if (n > room) break;
        room -= n;
        first = end - i;
    }
    for (uint32_t i = first; i != end; ++i) {
        const struct step *s = &steps[i % BALDUR_TRAIL_STEPS];
        const char *what = __atomic_load_n(&s->what, __ATOMIC_ACQUIRE);
        const size_t n = what ? line(s, what, now, hz, one) : 0;
        if (used + n + 1 > cap) break;                                  /* the other cores still run and may have put a longer one here */
        for (size_t k = 0; k < n; ++k) out[used++] = one[k];
    }
    if (cap) out[used] = 0;
    return used;
}

size_t baldur_trail_callers(uint64_t fp, int (*read)(uint64_t, uint64_t[2]), char *out, size_t cap)
{
    size_t used = 0;
    for (unsigned depth = 0; depth < 24 && fp && !(fp & 7); ++depth) {
        uint64_t record[2] = {0, 0};                                    /* the caller's frame, and where it goes on */
        char one[10 + 16];                                              /* "[callers] " and an address */
        if (!read(fp, record) || !record[1]) break;
        size_t n = text(one, depth ? " " : "[callers] ");
        n += hex(one + n, record[1] >> 55 & 1 ? record[1] | 0xffffffc000000000ull : record[1]);      /* signed from bit 38 on: the kernel's addresses have 38 bits here */
        if (used + n + 2 > cap) break;
        for (size_t k = 0; k < n; ++k) out[used++] = one[k];
        if (record[0] <= fp || record[0] - fp > 65536) break;
        fp = record[0];
    }
    if (used) out[used++] = '\n';
    if (cap) out[used < cap ? used : cap - 1] = 0;
    return used;
}

static uint64_t unsign(uint64_t address) { return address >> 55 & 1 ? address | 0xffffffc000000000ull : address; }
static int kernels(uint64_t address) { return address >> 32 == 0xfffffff0u && !(address & 3); }     /* the image and nothing else: the heap starts higher */

/* The frames from the one at ROOT down, as indices, the oldest first. */
enum { FRAMES = 28 };
static unsigned down(uint64_t low, const uint64_t *stack, size_t root, size_t *frames)
{
    unsigned n = 0;
    size_t at = root;
    for (size_t i = root; i >= 2 && n < FRAMES;) {
        i -= 2;
        if (stack[i] == low + 8 * at && kernels(unsign(stack[i + 1]))) frames[n++] = at = i;
    }
    return n;
}

size_t baldur_trail_stack(const char *who, uint64_t low, const uint64_t *stack, size_t count, char *out, size_t cap)
{
    size_t frames[FRAMES], best = 0, used = 0;
    unsigned most = 0;
    count &= ~(size_t)1;
    for (size_t root = count; root >= 2;) {
        root -= 2;
        if (stack[root] - low < 8 * count) continue;                    /* names a frame of this stack: not the oldest */
        const unsigned n = down(low, stack, root, frames);
        if (n > most) most = n, best = root;
    }
    char one[8 + 48 + 1 + 1 + 16];                                      /* "[stack] ", who, ":", " " and an address */
    size_t n = text(one, "[stack] ");
    n += text(one + n, who);
    one[n++] = ':';
    if (cap) out[0] = 0;
    if (!most || n + 2 > cap) return 0;
    most = down(low, stack, best, frames);
    for (unsigned i = most + 1; i-- && used + n + 2 <= cap;) {
        for (size_t k = 0; k < n; ++k) out[used++] = one[k];
        const uint64_t caller = unsign(stack[(i ? frames[i - 1] : best) + 1]);
        n = 0;
        if (!kernels(caller)) break;                                    /* only the oldest: it has no caller, or a program was interrupted */
        n = text(one, " ");
        n += hex(one + n, caller);
    }
    if (used + n + 2 <= cap) for (size_t k = 0; k < n; ++k) out[used++] = one[k];
    out[used++] = '\n';
    out[used] = 0;
    return used;
}

size_t baldur_trail_cores(int (*taken)(unsigned, uint32_t *, uint64_t *, uint64_t *), unsigned cores, uint64_t now, uint64_t hz, char *out, size_t cap)
{
    const uint64_t ms = hz / 1000 ? hz / 1000 : 1;
    size_t used = 0;
    for (unsigned core = 0; core < cores; ++core) {
        uint32_t number = 0;
        uint64_t entered = 0, left = 0;
        char one[8 + 20 + 6 + 8 + 5 + 20 + 7];                          /* the longest */
        if (!taken(core, &number, &entered, &left)) continue;
        const int in = entered > left;
        const uint64_t since = in ? entered : left;
        size_t n = text(one, used ? ", " : "[cores] ");
        n += decimal(one + n, core);
        if (!entered) n += text(one + n, " none yet");
        else {
            n += text(one + n, in ? " in " : " left ");
            n += hex(one + n, number);
            n += text(one + n, in ? " for " : " ");
            n += decimal(one + n, now > since ? (now - since) / ms : 0);
            n += text(one + n, in ? "ms" : "ms ago");
        }
        if (used + n + 2 > cap) break;
        for (size_t k = 0; k < n; ++k) out[used++] = one[k];
    }
    if (used) out[used++] = '\n';
    if (cap) out[used < cap ? used : cap - 1] = 0;
    return used;
}

enum { REGISTER_CORES = 8 };                                            /* a power of two */
static struct baldur_register registers[REGISTER_CORES], calls[REGISTER_CORES];
extern int cpu_number(void);

static struct baldur_register *go(struct baldur_register *r, const char *who, uint64_t where)
{
    r->who = who;
    r->where = where;
    __atomic_store_n(&r->entered, ticks(), __ATOMIC_RELEASE);
    r->where = where;                                                   /* when another thread of this core came between: else the end of this wait would not count */
    return r;
}

struct baldur_register *baldur_register_in(const char *who, uint64_t where)
{
    return go(&registers[(unsigned)cpu_number() % REGISTER_CORES], who, where);
}

struct baldur_register *baldur_firmware_in(const char *who, uint64_t what)
{
    return go(&calls[(unsigned)cpu_number() % REGISTER_CORES], who, what);
}

void baldur_register_out(struct baldur_register *r, uint64_t where)
{
    if (r->where == where) __atomic_store_n(&r->left, ticks(), __ATOMIC_RELEASE);      /* else another thread of that core has gone for one since */
}

static size_t marks(const struct baldur_register *of, const char *title, uint64_t now, uint64_t hz, char *out, size_t cap)
{
    const uint64_t ms = hz / 1000 ? hz / 1000 : 1;
    size_t used = 0;
    for (unsigned core = 0; core < REGISTER_CORES; ++core) {
        const struct baldur_register *r = &of[core];
        const uint64_t entered = r->entered, left = r->left, since = entered > left ? entered : left;
        const char *who = r->who;
        char one[12 + 20 + 6 + 16 + 1 + 16 + 5 + 20 + 7];              /* the longest */
        if (!entered || !who) continue;
        size_t n = text(one, used ? ", " : title);
        n += decimal(one + n, core);
        n += text(one + n, entered > left ? " in " : " left ");
        for (size_t k = 0; who[k] && k < 16; ++k) one[n++] = who[k];
        one[n++] = ' ';
        n += hex(one + n, r->where);
        n += text(one + n, entered > left ? " for " : " ");
        n += decimal(one + n, now > since ? (now - since) / ms : 0);
        n += text(one + n, entered > left ? "ms" : "ms ago");
        if (used + n + 2 > cap) break;
        for (size_t k = 0; k < n; ++k) out[used++] = one[k];
    }
    if (used) out[used++] = '\n';
    if (cap) out[used < cap ? used : cap - 1] = 0;
    return used;
}

size_t baldur_trail_registers(uint64_t now, uint64_t hz, char *out, size_t cap) { return marks(registers, "[registers] ", now, hz, out, cap); }
size_t baldur_trail_firmware(uint64_t now, uint64_t hz, char *out, size_t cap) { return marks(calls, "[firmware] ", now, hz, out, cap); }

static int begins(const char *who, const char *with)
{
    for (; *with; ++with, ++who) if (*who != *with) return 0;
    return 1;
}

uint64_t baldur_register_wait(const char *who, uint64_t least, uint64_t most)
{
    const uint64_t now = ticks();
    uint64_t hz;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(hz));
    uint64_t longest = 0;
    for (unsigned core = 0; core < REGISTER_CORES; ++core) {
        const uint64_t entered = registers[core].entered, left = registers[core].left;
        const char *name = registers[core].who;
        if (!name || !begins(name, who)) continue;
        const uint64_t waited = entered > left && now > entered ? (now - entered) / (hz / 1000 ? hz / 1000 : 1) : 0;
        if (waited > longest && waited <= most) longest = waited;
    }
    return longest >= least ? longest : 0;
}

// order [ROUNDS]: in which order does one core see another core's writes, and what does it cost to ask for an order? A plain program: it touches nothing but its
// own memory. For BACKLOG 253: an Intel program expects the order of an Intel processor ("TSO": writes appear in the order they were made, reads are made in
// order). Apple's cores can be told to keep it, for Rosetta. Does this chip keep it, or can it be told to?
//   clang -O2 -arch arm64 order.c -o order             the chip as it is
//   clang -O2 -arch x86_64 order.c -o order-intel      on a Mac: the same under Rosetta, which has to show 0
// Writer: data = 1, then flag = 1. Reader: flag, then data. Flag new and data old: not in order. The "met" column says how often the two met in the middle at all;
// 0 out of order means something only when that is large.
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <mach/mach_time.h>

enum { SLOTS = 4096, APART = 32 };                             // uint64_t: 256 bytes apart, no two in one line of any core
static uint64_t (*cells)[APART];                               // [2i] data, [2i + 1] flag
static uint8_t flagSeen[SLOTS], dataSeen[SLOTS];
static _Atomic int turn, done;
static int kind, rounds;

#ifdef __arm64__
static inline void put(uint64_t *p, uint64_t v) { __asm__ volatile("str %1, [%0]" :: "r"(p), "r"(v) : "memory"); }
static inline void putRelease(uint64_t *p, uint64_t v) { __asm__ volatile("stlr %1, [%0]" :: "r"(p), "r"(v) : "memory"); }
static inline uint64_t get(uint64_t *p) { uint64_t v; __asm__ volatile("ldr %0, [%1]" : "=r"(v) : "r"(p) : "memory"); return v; }
static inline uint64_t getAcquire(uint64_t *p) { uint64_t v; __asm__ volatile(".arch armv8.3-a\n\tldapr %0, [%1]" : "=r"(v) : "r"(p) : "memory"); return v; }
static inline void fence(void) { __asm__ volatile("dmb ish" ::: "memory"); }
#else
static inline void put(uint64_t *p, uint64_t v) { __asm__ volatile("movq %1, (%0)" :: "r"(p), "r"(v) : "memory"); }
static inline uint64_t get(uint64_t *p) { uint64_t v; __asm__ volatile("movq (%1), %0" : "=r"(v) : "r"(p) : "memory"); return v; }
#define putRelease put
#define getAcquire get
static inline void fence(void) { __asm__ volatile("mfence" ::: "memory"); }
#endif

// kinds: 0 as it comes, 1 only the writer asks for order, 2 only the reader, 3 both
static void *writer(void *none)
{
  for (int r = 1; r <= rounds; ++r) {
    while (atomic_load_explicit(&turn, memory_order_acquire) != r) { }
    for (int i = 0; i < SLOTS; ++i) {
      const int j = (i * 1031) % SLOTS;                       // jumps about, so that lines lie in different places of the caches
      put(&cells[2 * j][0], r);
      if (kind & 1) putRelease(&cells[2 * i + 1][0], r); else put(&cells[2 * i + 1][0], r);
    }
    atomic_fetch_add(&done, 1);
  }
  return none;
}

static void *reader(void *counts)
{
  uint64_t *n = counts;                                        // 0 met, 1 out of order
  for (int r = 1; r <= rounds; ++r) {
    while (atomic_load_explicit(&turn, memory_order_acquire) != r) { }
    for (int i = 0; i < SLOTS; ++i) {
      const int j = (i * 1031) % SLOTS;
      const uint64_t f = kind & 2 ? getAcquire(&cells[2 * i + 1][0]) : get(&cells[2 * i + 1][0]), d = get(&cells[2 * j][0]);
      flagSeen[i] = f == (uint64_t)r; dataSeen[i] = d == (uint64_t)r;
    }
    for (int i = 0; i < SLOTS; ++i) { n[0] += flagSeen[i] != dataSeen[i] || (i && flagSeen[i] != flagSeen[i - 1]); n[1] += flagSeen[i] && !dataSeen[i]; }
    atomic_fetch_add(&done, 1);
  }
  return NULL;
}

static double cost(int what)                                   // nanoseconds for one read or write, in its own first-level cache
{
  static uint64_t own[512];
  enum { N = 20000000 };
  mach_timebase_info_data_t tb; mach_timebase_info(&tb);
  double best = 1e9;
  for (int t = 0; t < 3; ++t) {
    const uint64_t a = mach_absolute_time();
    for (int i = 0; i < N; ++i) {
      uint64_t *p = &own[i & 511];
      switch (what) { case 0: get(p); break; case 1: getAcquire(p); break; case 2: put(p, i); break; case 3: putRelease(p, i); break; default: put(p, i); fence(); }
    }
    const double ns = (double)(mach_absolute_time() - a) * tb.numer / tb.denom / N;
    if (ns < best) best = ns;
  }
  return best;
}

int main(int count, char **word)
{
  rounds = count > 1 ? atoi(word[1]) : 20000;
  cells = aligned_alloc(16384, 2 * SLOTS * sizeof *cells);
  static const char *const names[] = {"as it comes", "writer asks for order", "reader asks for order", "both ask"};
  int result = 0;
  for (kind = 0; kind < 4; ++kind) {
    for (int i = 0; i < 2 * SLOTS; ++i) cells[i][0] = 0;
    uint64_t n[2] = {0, 0};
    pthread_t a, b;
    turn = 0; done = 2;
    pthread_create(&a, NULL, writer, NULL); pthread_create(&b, NULL, reader, n);
    for (int r = 1; r <= rounds; ++r) { while (atomic_load(&done) != 2) { } atomic_store(&done, 0); atomic_store_explicit(&turn, r, memory_order_release); }
    pthread_join(a, NULL); pthread_join(b, NULL);
    printf("%-22s %9llu met, %8llu out of order\n", names[kind], n[0], n[1]);
    if (kind == 3 && n[1]) result = 1;
  }
  printf("one read %.2f ns, asking for order %.2f; one write %.2f, asking for order %.2f, with a full fence %.2f\n", cost(0), cost(1), cost(2), cost(3), cost(4));
  return result;
}

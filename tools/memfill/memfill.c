// tools/memfill: fills MB megabytes with a pattern that is different in every word, keeps them for SECONDS, reads all of it back. usage: memfill MB [SECONDS [ROUNDS]]
// For new memory (backlog item 63): a page that somebody else writes to, or that does not exist, shows as a wrong word. Prints OK or the first wrong ones.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <pthread.h>

enum { kThreads = 6 };
static uint64_t *memory, words, seed;
static uint64_t mix(uint64_t x) { x ^= x >> 33; x *= 0xff51afd7ed558ccdull; x ^= x >> 33; return x; }
static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static void *fill(void *arg) {
    const uint64_t me = (uint64_t)arg, from = words / kThreads * me, to = me == kThreads - 1 ? words : from + words / kThreads;
    for (uint64_t i = from; i < to; ++i) memory[i] = mix(i + seed);
    return NULL;
}
static void *check(void *arg) {
    const uint64_t me = (uint64_t)arg, from = words / kThreads * me, to = me == kThreads - 1 ? words : from + words / kThreads;
    uint64_t wrong = 0;
    for (uint64_t i = from; i < to; ++i)
        if (memory[i] != mix(i + seed) && wrong++ < 4) printf("wrong at %#llx: %#llx for %#llx\n", i * 8, memory[i], mix(i + seed));
    return (void *)wrong;
}
static uint64_t all(void *(*work)(void *)) {
    pthread_t t[kThreads];
    uint64_t sum = 0;
    for (uint64_t i = 0; i < kThreads; ++i) pthread_create(&t[i], NULL, work, (void *)i);
    for (int i = 0; i < kThreads; ++i) { void *r; pthread_join(t[i], &r); sum += (uint64_t)r; }
    return sum;
}
int main(int argc, char **argv) {
    const uint64_t mb = argc > 1 ? strtoull(argv[1], NULL, 0) : 0;
    const unsigned rest = argc > 2 ? (unsigned)atoi(argv[2]) : 5, rounds = argc > 3 ? (unsigned)atoi(argv[3]) : 1;
    if (!mb) { puts("usage: memfill MB [SECONDS [ROUNDS]]"); return 2; }
    words = mb << 17;
    memory = mmap(NULL, mb << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    if (memory == MAP_FAILED) { perror("mmap"); return 1; }
    uint64_t bad = 0;
    for (unsigned r = 0; r < rounds; ++r) {
        seed = mix((uint64_t)getpid() << 32 | r);
        const double a = now();
        all(fill);
        const double b = now();
        sleep(rest);
        const double c = now();
        const uint64_t wrong = all(check);
        bad += wrong;
        printf("round %u: %llu MB written in %.1f s, read in %.1f s, %llu words wrong\n", r + 1, mb, b - a, now() - c, wrong);
        fflush(stdout);
    }
    puts(bad ? "WRONG" : "OK");
    return bad != 0;
}

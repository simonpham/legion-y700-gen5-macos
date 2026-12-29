// storetest FILE MEGABYTES ROUNDS [PAUSE_MS]: writes numbers that depend on their place and the round, pushes them out to the flash (F_FULLFSYNC), reads them back
// past the cache (F_NOCACHE, and the pages thrown out first) and counts every wrong 8 bytes. With PAUSE_MS it rests between the pieces, so that
// the storage's link falls asleep and wakes each time: that is where a slow memory would show.
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
static inline uint64_t mix(uint64_t x) { x ^= x >> 30; x *= 0xbf58476d1ce4e5b9ull; x ^= x >> 27; x *= 0x94d049bb133111ebull; return x ^ x >> 31; }
int main(int n, char **a)
{
    if (n < 4) return fprintf(stderr, "storetest FILE MEGABYTES ROUNDS [PAUSE_MS]\n"), 2;
    const size_t piece = 4u << 20, pieces = strtoul(a[2], 0, 10) / 4; const int rounds = atoi(a[3]); const useconds_t rest = n > 4 ? atoi(a[4]) * 1000 : 0;
    uint64_t *b = mmap(0, piece, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); if (b == MAP_FAILED) return perror("mmap"), 2;
    uint64_t wrong = 0, seen = 0; double w = 0, r = 0;
    for (int k = 0; k < rounds; ++k) {
        int f = open(a[1], O_RDWR | O_CREAT | O_TRUNC, 0600); if (f < 0) return perror(a[1]), 2;
        fcntl(f, F_NOCACHE, 1); double t = now();
        for (size_t p = 0; p < pieces; ++p) {
            for (size_t i = 0; i < piece / 8; ++i) b[i] = mix((uint64_t)k << 48 ^ (p * piece / 8 + i));
            const double s = now(); if (write(f, b, piece) != (ssize_t)piece) return perror("write"), 2; w += now() - s; if (rest) usleep(rest);
        }
        t = now(); if (fcntl(f, F_FULLFSYNC)) return perror("sync"), 2; w += now() - t; close(f);
        f = open(a[1], O_RDONLY); fcntl(f, F_NOCACHE, 1);
        void *m = mmap(0, pieces * piece, PROT_READ, MAP_SHARED, f, 0); if (m != MAP_FAILED) { msync(m, pieces * piece, MS_INVALIDATE); munmap(m, pieces * piece); }
        for (size_t p = 0; p < pieces; ++p) {
            const double s = now(); if (read(f, b, piece) != (ssize_t)piece) return printf("read: %s\n", strerror(errno)), 1; r += now() - s; if (rest) usleep(rest);
            for (size_t i = 0; i < piece / 8; ++i, ++seen) if (b[i] != mix((uint64_t)k << 48 ^ (p * piece / 8 + i))) { if (++wrong <= 4) printf("round %d, byte %zu: %016llx\n", k, p * piece + i * 8, b[i]); }
        }
        close(f);
    }
    unlink(a[1]); const double mb = (double)pieces * 4 * rounds;
    printf("%llu of %llu wrong; %.0f MB written at %.0f MB/s, read at %.0f MB/s\n", wrong, seen, mb, mb / w, mb / r); return wrong != 0;
}

// uncached: does memory that is not cached keep what was written to it, and does it bear an unaligned access?
// The kernel zeroes fresh pages through its cached view. If those lines are still dirty when the pages become uncached, they are written back later, over the new content.
// Each round makes shared pictures (IOSurface) in one cache mode, writes a pattern at once, pushes everything out of the caches, and reads the pattern back.
//   clang -fobjc-arc -framework Foundation -framework IOSurface uncached.m -o uncached     (tablet: -arch arm64e -mmacosx-version-min=26.0)
//   uncached [ROUNDS]
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#include <setjmp.h>
#include <signal.h>

static sigjmp_buf gBack;
static void fault(int s) { siglongjmp(gBack, s); }

int main(int argc, char **argv) {
    @autoreleasepool {
        const unsigned rounds = argc > 1 ? (unsigned)atoi(argv[1]) : 12, each = 8;
        const size_t bytes = 4 << 20, sweep = 96 << 20;
        const struct { const char *name; unsigned mode; } modes[] = {{"as the system likes", 0}, {"not cached", 0x100}, {"write through", 0x200}, {"copy back", 0x300}, {"write combined", 0x400}};
        volatile uint8_t *big = malloc(sweep);
        signal(SIGBUS, fault), signal(SIGSEGV, fault);
        unsigned faults = 0; uint64_t bad = 0;
        for (unsigned m = 0; m < sizeof modes / sizeof *modes; ++m) {
            uint64_t zero = 0, other = 0, words = 0; unsigned missing = 0;
            for (unsigned r = 0; r < rounds; ++r) @autoreleasepool {
                IOSurfaceRef s[8];
                for (unsigned i = 0; i < each; ++i) {
                    NSDictionary *p = @{(id)kIOSurfaceWidth: @1024, (id)kIOSurfaceHeight: @1024, (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfaceBytesPerRow: @4096,
                                        (id)kIOSurfaceAllocSize: @(bytes), (id)kIOSurfaceCacheMode: @(modes[m].mode)};
                    s[i] = IOSurfaceCreate((CFDictionaryRef)p);
                    if (!s[i]) { ++missing; continue; }
                    volatile uint64_t *w = IOSurfaceGetBaseAddress(s[i]);                   // no lock: a lock may clean the caches for us
                    for (size_t k = 0; k < bytes / 8; ++k) w[k] = 0x5a5a000000000000ull | (uint64_t)(r * each + i) << 32 | k;
                }
                for (size_t k = 0; k < sweep; k += 64) big[k] = (uint8_t)(k + r);           // more than all caches hold
                for (unsigned i = 0; i < each; ++i) {
                    if (!s[i]) continue;
                    volatile uint64_t *w = IOSurfaceGetBaseAddress(s[i]);
                    for (size_t k = 0; k < bytes / 8; ++k, ++words) {
                        const uint64_t v = w[k];
                        if (v != (0x5a5a000000000000ull | (uint64_t)(r * each + i) << 32 | k)) v ? ++other : ++zero;
                    }
                    CFRelease(s[i]);
                }
            }
            printf("%-20s %llu words, %llu became zero, %llu something else%s", modes[m].name, words, zero, other, missing ? ", some pictures could not be made" : "");
            bad += zero + other;
            NSDictionary *p = @{(id)kIOSurfaceWidth: @64, (id)kIOSurfaceHeight: @64, (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfaceCacheMode: @(modes[m].mode)};
            IOSurfaceRef one = IOSurfaceCreate((CFDictionaryRef)p);
            const int sig = sigsetjmp(gBack, 1);
            if (!sig && one) {
                uint8_t *b = IOSurfaceGetBaseAddress(one);
                *(volatile uint64_t *)(b + 3) = 0x1122334455667788ull;                      // not aligned
                const bool same = *(volatile uint64_t *)(b + 3) == 0x1122334455667788ull;
                printf("; unaligned access %s\n", same ? "fine" : "WRONG"); bad += !same;
            } else if (sig) { ++faults; printf("; unaligned access: signal %d\n", sig); }
            else printf("\n");
            if (one) CFRelease(one);
        }
        printf("uncached: %llu wrong, %u faults\n", bad, faults);
        return bad || faults;
    }
}

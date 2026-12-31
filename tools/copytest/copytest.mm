// tools/copytest: buffer copies of the graphics chip, right and fast? A driver has several ways to do them (the command processor word by word, the 2D engine in
// blocks), each with rules of its own about where a copy may begin. This tries all kinds of places and lengths against the same done by the processor.
//   copytest check [ROUNDS]   ROUNDS (default 60) times 40 copies in one encoder, 4 bytes to 3 MB, at any place that is a multiple of 4, close beside each other, so that
//                             a word written beside its place is seen. Some continue with what the last copy wrote. Prints the first wrong word of a round.
//   copytest speed            us for a copy by length, GB/s for the long ones: source and destination alike in their last 64 bytes, and not; alone, and 64 in one encoder
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o copytest copytest.mm && codesign -s - -f copytest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <random>
#include <vector>
static id<MTLDevice> dev; static id<MTLCommandQueue> queue;
struct Copy { size_t from, to, size; };
static double run(id<MTLBuffer> a, id<MTLBuffer> b, const std::vector<Copy> &all, bool many)
{
    id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; bool first = true;
    for (const Copy &c : all) { if (!first && !many) { [e endEncoding]; e = [cb blitCommandEncoder]; } first = false; [e copyFromBuffer:a sourceOffset:c.from toBuffer:b destinationOffset:c.to size:c.size]; }
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%s\n", cb.error.localizedDescription.UTF8String); exit(1); }
    return cb.GPUEndTime - cb.GPUStartTime;
}
static int check(int rounds)
{
    const size_t bytes = 48 << 20, words = bytes / 4; id<MTLBuffer> a = [dev newBufferWithLength:bytes options:0], b = [dev newBufferWithLength:bytes options:0]; std::vector<uint32_t> model(words); std::mt19937 rnd(1); int bad = 0;
    for (size_t n = 0; n < words; ++n) ((uint32_t *)a.contents)[n] = uint32_t(n * 2654435761u) | 1;
    for (int r = 0; r < rounds; ++r) @autoreleasepool {
        uint32_t *to = (uint32_t *)b.contents; const uint32_t *from = (const uint32_t *)a.contents; for (size_t n = 0; n < words; ++n) to[n] = model[n] = 0xee000000u | uint32_t(n);
        std::vector<Copy> all; size_t at = rnd() % 64 * 4;
        id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        for (int n = 0; n < 40; ++n) {
            const size_t size = size_t(std::exp(std::uniform_real_distribution<double>(std::log(4.0), std::log(3.0e6))(rnd))) & ~size_t(3); if (at + size + 256 > bytes) break;
            const size_t source = rnd() % ((bytes - size) / 4) * 4, exact = rnd() % 3 ? source : (source & ~size_t(63)) + (at & 63);            // a third of them alike in their last 64 bytes
            const size_t f = exact + size <= bytes ? exact : source & ~size_t(63); if (f + size > bytes) continue;
            const bool again = n && rnd() % 5 == 0 && all.back().size >= size;                                              // reads what the copy before has just written
            if (again) { const Copy &l = all.back(); [e copyFromBuffer:b sourceOffset:l.to toBuffer:b destinationOffset:at size:size]; memmove((char *)model.data() + at, (char *)model.data() + l.to, size); }
            else { [e copyFromBuffer:a sourceOffset:f toBuffer:b destinationOffset:at size:size]; memcpy((char *)model.data() + at, (const char *)from + f, size); }
            all.push_back({again ? all.back().to : f, at, size}); at += size + (rnd() % 3 ? rnd() % 16 * 4 : 0);
        }
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (cb.error) { printf("%s\n", cb.error.localizedDescription.UTF8String); return 1; }
        for (size_t n = 0; n < words; ++n) if (to[n] != model[n]) {
            size_t wrong = 0; for (size_t k = n; k < words; ++k) wrong += to[k] != model[k]; ++bad;
            const Copy *c = nullptr; for (const Copy &x : all) if (x.to <= n * 4) c = &x;
            printf("round %d: %zu words wrong, the first at %zu: %08x, not %08x", r, wrong, n * 4, to[n], model[n]); if (c) printf("; the copy there: from ...%02zx to ...%02zx, %zu bytes, word %zu of it", c->from & 255, c->to & 255, c->size, n - c->to / 4); printf("\n"); break;
        }
    }
    printf("%s: %d of %d rounds wrong\n", dev.name.UTF8String, bad, rounds); return bad > 0;
}
static void speed()
{
    const size_t bytes = 128 << 20; id<MTLBuffer> a = [dev newBufferWithLength:bytes options:0], b = [dev newBufferWithLength:bytes options:0]; memset(a.contents, 1, bytes); memset(b.contents, 2, bytes);
    printf("%s\n    bytes        alike, alone      64 in one      not alike, alone      64 in one\n", dev.name.UTF8String);
    for (size_t size : {64, 256, 1024, 4096, 16384, 32768, 65536, 262144, 1048576, 16777216}) {
        printf("%9zu", size); const size_t room = (size + 1024) & ~size_t(255);
        for (int odd = 0; odd < 2; ++odd) for (int many = 0; many < 2; ++many) @autoreleasepool {
            std::vector<Copy> all; for (size_t n = 0; n < 64 && (n + 1) * room < bytes; ++n) all.push_back({n * room + (odd ? 20 : 0), n * room, size});
            double best = 1e9; for (int n = 0; n < 12; ++n) best = std::min(best, run(a, b, all, many)); best /= all.size();
            printf("  %8.2f us", best * 1e6); if (size >= 65536) printf(" %5.1f", size / best / 1e9); else printf("      ");
        }
        printf("\n"); fflush(stdout);
    }
}
int main(int argc, char **argv)
{
    @autoreleasepool {
        dev = MTLCreateSystemDefaultDevice(); queue = [dev newCommandQueue];
        if (argc > 1 && !strcmp(argv[1], "check")) return check(argc > 2 ? atoi(argv[2]) : 60);
        if (argc > 1 && !strcmp(argv[1], "speed")) return speed(), 0;
        return fprintf(stderr, "copytest check [ROUNDS] | speed\n"), 2;
    }
}

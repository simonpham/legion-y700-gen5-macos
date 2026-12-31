// tools/simdcopy: the copy between device and threadgroup memory that the threads of a SIMD group do together (air.simdgroup_async_copy_2d). Apple's matrix kernels
// use it, no header has it. Every way of asking for one, to compare with another Mac's.
//   make.sh OUT        builds simdcopy and copies.metallib into OUT (on a Mac with the shader farm's mklib)
//   simdcopy copies.metallib OUT [NAMEPART]      the results are compared with: mpstest compare A B
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
struct Way { uint64_t to_row, to_step, to_w, to_h, from_row, from_step, from_w, from_h, x, y; };   // as copies.metal has it
struct Case { const char *name; Way w; unsigned threads, groups; };
static const Case cases[] = {
    {"8 x 4 of rows of 16", {8, 1, 8, 4, 16, 1, 8, 4, 0, 0}, 32, 1}, {"one", {8, 1, 1, 1, 16, 1, 1, 1, 0, 0}, 32, 1}, {"16 x 16", {16, 1, 16, 16, 20, 1, 16, 16, 0, 0}, 32, 1}, {"100 x 3", {100, 1, 100, 3, 101, 1, 100, 3, 0, 0}, 32, 1},
    {"3 x 33", {3, 1, 3, 33, 7, 1, 3, 33, 0, 0}, 32, 1}, {"nothing", {8, 1, 0, 0, 16, 1, 8, 8, 0, 0}, 32, 1}, {"the source is narrower", {8, 1, 8, 8, 16, 1, 5, 8, 0, 0}, 32, 1}, {"the source is lower", {8, 1, 8, 8, 16, 1, 8, 3, 0, 0}, 32, 1},
    {"the source is smaller both ways", {8, 1, 8, 8, 16, 1, 5, 3, 0, 0}, 32, 1}, {"the source is empty", {8, 1, 8, 8, 16, 1, 0, 0, 0, 0}, 32, 1}, {"the source is larger", {8, 1, 8, 8, 16, 1, 12, 14, 0, 0}, 32, 1}, {"from column 3 of row 2", {8, 1, 8, 8, 16, 1, 16, 16, 3, 2}, 32, 1},
    {"from column 3 of row 2, the source ends", {8, 1, 8, 8, 16, 1, 7, 6, 3, 2}, 32, 1}, {"from before the start", {8, 1, 8, 8, 16, 1, 8, 8, uint64_t(-3), uint64_t(-2)}, 32, 1}, {"from before the start, smaller", {8, 1, 8, 8, 16, 1, 4, 5, uint64_t(-1), uint64_t(-1)}, 32, 1}, {"from beyond the end", {8, 1, 8, 8, 16, 1, 7, 6, 9, 9}, 32, 1}, {"with gaps between the rows", {13, 1, 8, 8, 16, 1, 8, 8, 0, 0}, 32, 1}, {"rows shorter than the piece", {5, 1, 8, 4, 16, 1, 8, 4, 0, 0}, 32, 1},
    {"every second place", {20, 2, 8, 8, 16, 1, 8, 8, 0, 0}, 32, 1}, {"from every third place", {8, 1, 8, 8, 40, 3, 8, 8, 0, 0}, 32, 1}, {"steps in both", {40, 3, 8, 8, 40, 2, 8, 6, 1, 1}, 32, 1}, {"by 20 threads", {16, 1, 16, 16, 20, 1, 16, 16, 0, 0}, 20, 1}, {"by one thread", {16, 1, 16, 16, 20, 1, 16, 16, 0, 0}, 1, 1},
    {"by the first of four SIMD groups", {16, 1, 16, 16, 20, 1, 13, 11, 0, 0}, 128, 1}, {"by the first of a group and a half", {16, 1, 16, 16, 20, 1, 13, 11, 0, 0}, 48, 1}, {"three groups, each its own", {8, 1, 8, 8, 16, 1, 8, 8, 0, 0}, 64, 3},
};
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) { fprintf(stderr, "simdcopy copies.metallib OUT [NAMEPART]\n"); return 2; } const char *only = argc > 3 ? argv[3] : ""; setvbuf(stdout, nullptr, _IOLBF, 0);
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *e = nil; id<MTLLibrary> lib = [dev newLibraryWithURL:[NSURL fileURLWithPath:@(argv[1])] error:&e];
        if (!lib) { printf("%s\n", e.localizedDescription.UTF8String); return 1; } FILE *f = fopen(argv[2], "wb"); if (!f) { perror(argv[2]); return 1; } const NSUInteger bytes = 65536; int done = 0, refused = 0;
        for (NSString *fn in [lib.functionNames sortedArrayUsingSelector:@selector(compare:)]) {
            id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:fn] error:&e]; if (!p) { printf("refused %s: %.200s\n", fn.UTF8String, e.localizedDescription.UTF8String); ++refused; continue; }
            for (const Case &c : cases) { const std::string name = std::string(fn.UTF8String) + ", " + c.name; if (!strstr(name.c_str(), only)) continue;
                id<MTLBuffer> a = [dev newBufferWithLength:bytes options:0], o = [dev newBufferWithLength:bytes options:0]; uint32_t s = 7; for (NSUInteger i = 0; i < bytes / 4; ++i) { s = s * 1664525u + 1013904223u; ((uint32_t *)a.contents)[i] = s >> 7 | s << 25 | 1; } memset(o.contents, 0xee, bytes);
                id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [b computeCommandEncoder]; [q setComputePipelineState:p]; [q setBuffer:a offset:0 atIndex:0]; [q setBuffer:o offset:0 atIndex:1]; [q setBytes:&c.w length:sizeof c.w atIndex:2]; [q setThreadgroupMemoryLength:16384 atIndex:0];
                [q dispatchThreadgroups:MTLSizeMake(c.groups, 1, 1) threadsPerThreadgroup:MTLSizeMake(c.threads, 1, 1)]; [q endEncoding]; [b commit]; [b waitUntilCompleted]; if (b.error) { printf("FAILED %s: %s\n", name.c_str(), b.error.localizedDescription.UTF8String); ++refused; continue; }
                std::vector<float> v(bytes); for (NSUInteger i = 0; i < bytes; ++i) v[i] = ((uint8_t *)o.contents)[i]; const uint32_t len = uint32_t(name.size()), n = uint32_t(bytes); fwrite(&len, 4, 1, f); fwrite(name.data(), 1, len, f); fwrite(&n, 4, 1, f); fwrite(v.data(), 4, n, f); ++done; } }
        fclose(f); printf("%s: %d results, %d refused\n", dev.name.UTF8String, done, refused); return refused != 0;
    }
}

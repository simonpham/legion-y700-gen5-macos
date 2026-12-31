// tools/longvec: vectors of 32, 64 and 128 numbers in all the ways a kernel can use them, to compare with another Mac's. longvec.metal is compiled where it runs.
//   xcrun clang++ -O1 -std=c++20 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal longvec.mm -o longvec && codesign -s - -f longvec
//   longvec longvec.metal OUT [NAMEPART]      the results are compared with: mpstest compare A B
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>
static float of_half(uint16_t h) { _Float16 f; memcpy(&f, &h, 2); return float(f); }
static float of_bfloat(uint16_t h) { const uint32_t u = uint32_t(h) << 16; float f; memcpy(&f, &u, 4); return f; }
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) { fprintf(stderr, "longvec longvec.metal OUT [NAMEPART]\n"); return 2; }
        const char *only = argc > 3 ? argv[3] : ""; setvbuf(stdout, nullptr, _IOLBF, 0);
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; NSError *e = nil;
        NSString *source = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&e];
        id<MTLLibrary> lib = source ? [dev newLibraryWithSource:source options:nil error:&e] : nil;
        if (!lib) { printf("%s\n", e.localizedDescription.UTF8String); return 1; }
        FILE *f = fopen(argv[2], "wb"); if (!f) { perror(argv[2]); return 1; }
        int done = 0, refused = 0, failed = 0; const NSUInteger bytes = 32768;
        for (NSString *fn in [lib.functionNames sortedArrayUsingSelector:@selector(compare:)]) {
            if (!strstr(fn.UTF8String, only)) continue;
            NSArray<NSString *> *words = [fn componentsSeparatedByString:@"_"]; NSString *type = words[1]; const NSUInteger numbers = NSUInteger(words[2].integerValue);
            id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:fn] error:&e];
            if (!p) { printf("refused %s: %.200s\n", fn.UTF8String, e.localizedDescription.UTF8String); ++refused; continue; }
            const bool half = [type isEqualToString:@"half"], bfloat = [type isEqualToString:@"bfloat"], single = [type isEqualToString:@"float"], fp = half || bfloat || single;
            const NSUInteger size = half || bfloat || [type isEqualToString:@"ushort"] ? 2 : [type isEqualToString:@"uchar"] ? 1 : 4;
            for (uint32_t n : {0u, 1u, 3u, 6u}) {
                id<MTLBuffer> in[2] = {[dev newBufferWithLength:bytes options:0], [dev newBufferWithLength:bytes options:0]}, o = [dev newBufferWithLength:bytes options:0]; uint32_t s = 7;
                for (id<MTLBuffer> b : in) for (NSUInteger i = 0; i < bytes / size; ++i) {
                    s = s * 1664525u + 1013904223u; uint8_t *at = (uint8_t *)b.contents + i * size;
                    if (!fp) { memcpy(at, &s, size); continue; }
                    const float x = (int(s >> 25) - 64) / 8.0f; const _Float16 h = _Float16(x); uint32_t u; memcpy(&u, &x, 4); const uint16_t bf = uint16_t(u >> 16);
                    memcpy(at, single ? (const void *)&x : half ? (const void *)&h : (const void *)&bf, size);
                }
                memset(o.contents, 0x55, bytes);
                id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLComputeCommandEncoder> q = [c computeCommandEncoder]; [q setComputePipelineState:p];
                [q setBuffer:in[0] offset:0 atIndex:0]; [q setBuffer:in[1] offset:0 atIndex:1]; [q setBuffer:o offset:0 atIndex:2]; [q setBytes:&n length:4 atIndex:3];
                if ([fn hasPrefix:@"shared"]) [q setThreadgroupMemoryLength:16 * size * numbers atIndex:0];
                [q dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)]; [q endEncoding]; [c commit]; [c waitUntilCompleted];
                if (c.error) { printf("FAILED %s: %s\n", fn.UTF8String, c.error.localizedDescription.UTF8String); ++failed; continue; }
                std::vector<float> v(20 * numbers); const uint8_t *r = (const uint8_t *)o.contents;
                for (size_t i = 0; i < v.size(); ++i) {
                    uint32_t u = 0; memcpy(&u, r + i * size, size); float x; memcpy(&x, &u, 4);
                    v[i] = half ? of_half(uint16_t(u)) : bfloat ? of_bfloat(uint16_t(u)) : single ? x : size == 4 ? float(u >> 16) * 65536.0f + float(u & 0xffff) : float(u);
                }
                const std::string name = std::string(fn.UTF8String) + ", " + std::to_string(n); const uint32_t len = uint32_t(name.size()), count = uint32_t(v.size());
                fwrite(&len, 4, 1, f); fwrite(name.data(), 1, len, f); fwrite(&count, 4, 1, f); fwrite(v.data(), 4, count, f); ++done;
            }
        }
        fclose(f); printf("%s: %d results, %d refused, %d failed\n", dev.name.UTF8String, done, refused, failed); return refused || failed;
    }
}

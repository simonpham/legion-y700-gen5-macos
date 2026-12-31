// topk [WIDTH [ROWS [K]]]: the K largest of each row by MPSGraph (K = 1 to 13, or K alone), against sorting on the processor. From K = 5 on Apple's program
// takes several rounds, and our driver lost its buffers from the second on (BACKLOG 212).
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShadersGraph/MetalPerformanceShadersGraph.h>
#include <algorithm>
#include <vector>
#include <string>
int main(int argc, char **argv)
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> q = [dev newCommandQueue];
        const int w = argc > 1 ? atoi(argv[1]) : 50, rows = argc > 2 ? atoi(argv[2]) : 111;
        printf("%s, %d rows of %d\n", dev.name.UTF8String, rows, w);
        std::vector<float> in(w * rows);
        uint32_t s = 7;
        int wrongs = 0;
        for (float &v : in) s = s * 1664525u + 1013904223u, v = float(s >> 8) / 16777216.f + 0.001f;
        for (int k = argc > 3 ? atoi(argv[3]) : 1; k <= (argc > 3 ? atoi(argv[3]) : 13) && k <= w; ++k) @autoreleasepool {
            MPSGraph *g = [MPSGraph new];
            MPSGraphTensor *p = [g placeholderWithShape:@[@(rows), @(w)] dataType:MPSDataTypeFloat32 name:nil];
            NSArray<MPSGraphTensor *> *r = [g topKWithSourceTensor:p k:k name:nil];
            MPSGraphTensorData *d = [[MPSGraphTensorData alloc] initWithDevice:[MPSGraphDevice deviceWithMTLDevice:dev]
                                                                         data:[NSData dataWithBytes:in.data() length:in.size() * 4] shape:@[@(rows), @(w)] dataType:MPSDataTypeFloat32];
            NSDictionary *o = [g runWithMTLCommandQueue:q feeds:@{p: d} targetTensors:r targetOperations:nil];
            std::vector<float> v(rows * k);
            std::vector<int32_t> at(rows * k);
            [[o[r[0]] mpsndarray] readBytes:v.data() strideBytes:nil];
            [[o[r[1]] mpsndarray] readBytes:at.data() strideBytes:nil];
            std::vector<int> bad(k), badAt(k);
            float first = 0;
            for (int y = 0; y < rows; ++y) {
                std::vector<int> n(w);
                for (int x = 0; x < w; ++x) n[x] = x;
                const float *row = in.data() + y * w;
                std::stable_sort(n.begin(), n.end(), [&](int a, int b) { return row[a] > row[b]; });
                for (int i = 0; i < k; ++i) {
                    if (v[y * k + i] != row[n[i]]) { if (!bad[i] && !first) first = v[y * k + i]; ++bad[i]; }
                    badAt[i] += at[y * k + i] != n[i];
                }
            }
            std::string a, b;
            for (int i = 0; i < k; ++i) a += " " + std::to_string(bad[i]), b += " " + std::to_string(badAt[i]);
            const bool wrong = std::any_of(bad.begin(), bad.end(), [](int n) { return n; }) || std::any_of(badAt.begin(), badAt.end(), [](int n) { return n; });
            if (wrong) printf("k %2d: values wrong%s; places wrong%s; the first wrong one reads %g\n", k, a.c_str(), b.c_str(), first), ++wrongs;
            else printf("k %2d: right\n", k);
        }
        printf("%d wrong\n", wrongs);
        return wrongs != 0;
    }
}

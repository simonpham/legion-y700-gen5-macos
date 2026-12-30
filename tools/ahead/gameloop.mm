// tools/ahead/gameloop: a game with one thread: it calculates for some ms, then hands in the picture's command buffers one after the other, and never has more than three
// pictures under way. Does the thread get stuck while it hands them in? Then the chip runs dry during the next calculation and the game loses pictures.
// gameloop [SECONDS]      one line for each kind of game
// Build: clang++ -std=c++20 -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -framework Foundation -framework Metal gameloop.mm -o gameloop
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <sys/resource.h>
#include <vector>
static const char *kSource = "#include <metal_stdlib>\nusing namespace metal;\nkernel void work(device float *o [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { float v = i; for (uint k = 0; k < n; ++k) v = fma(v, 0.999f, 0.5f); o[i & 1023u] = v; }";
static double now() { return double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6; }
int main(int argc, char **argv) {
  @autoreleasepool {
    const double seconds = argc > 1 ? atof(argv[1]) : 2; id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[[d newLibraryWithSource:@(kSource) options:nil error:&e] newFunctionWithName:@"work"] error:&e]; if (!p) { printf("%s\n", e.description.UTF8String); return 1; }
    id<MTLBuffer> o = [d newBufferWithLength:4096 options:MTLResourceStorageModeShared];
    auto job = [&](uint32_t n) { id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [c computeCommandEncoder]; [x setComputePipelineState:p]; [x setBuffer:o offset:0 atIndex:0]; [x setBytes:&n length:4 atIndex:1]; [x dispatchThreads:MTLSizeMake(65536, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [x endEncoding]; return c; };
    double per = 0; for (int round = 0; round < 12; ++round) { id<MTLCommandBuffer> c = job(20000); [c commit]; [c waitUntilCompleted]; per = (c.GPUEndTime - c.GPUStartTime) * 1e3 / 20000; }
    // What handing in costs for tiny jobs, as browsers make them: one at a time, and twenty in a row.
    for (int row : {1, 20}) { rusage u0, u1; getrusage(RUSAGE_SELF, &u0); const double from = now(); const int rounds = 1500 / row; for (int r = 0; r < rounds; ++r) @autoreleasepool { id<MTLCommandBuffer> c = nil; for (int i = 0; i < row; ++i) { c = job(50); [c commit]; } [c waitUntilCompleted]; }
      const double took = now() - from; getrusage(RUSAGE_SELF, &u1); auto ms = [](const rusage &u) { return (u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1e3 + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e3; };
      printf("tiny jobs, %2d in a row and a wait: %6.1f us each, %6.1f us of a processor each\n", row, took * 1e3 / (rounds * row), (ms(u1) - ms(u0)) * 1e3 / (rounds * row)); }
    struct Kind { const char *name; double cpu; std::vector<double> gpu; };
    const Kind kinds[] = {{"8 ms processor, 5 x 1.6 ms graphics", 8, {1.6, 1.6, 1.6, 1.6, 1.6}}, {"8 ms processor, 1 x 8 ms graphics", 8, {8}}, {"4 ms processor, 10 x 1.2 ms graphics", 4, {1.2, 1.2, 1.2, 1.2, 1.2, 1.2, 1.2, 1.2, 1.2, 1.2}}, {"12 ms processor, 3 x 1 ms graphics", 12, {1, 1, 1}}, {"8 ms processor, 0.2 0.3 5 0.5 2 ms graphics", 8, {0.2, 0.3, 5, 0.5, 2}}};
    for (const Kind &k : kinds) { dispatch_semaphore_t places = dispatch_semaphore_create(3); int pictures = 0; std::vector<double> stood; const double from = now();
      while (now() - from < seconds * 1e3) @autoreleasepool { dispatch_semaphore_wait(places, DISPATCH_TIME_FOREVER); const double until = now() + k.cpu; while (now() < until) {}
        double in = 0; for (size_t i = 0; i < k.gpu.size(); ++i) { id<MTLCommandBuffer> c = job(uint32_t(k.gpu[i] / per)); if (i + 1 == k.gpu.size()) [c addCompletedHandler:^(id<MTLCommandBuffer>) { dispatch_semaphore_signal(places); }]; const double a = now(); [c commit]; in += now() - a; }
        stood.push_back(in); ++pictures; }
      const double took = now() - from; for (int i = 0; i < 3; ++i) dispatch_semaphore_wait(places, DISPATCH_TIME_FOREVER); for (int i = 0; i < 3; ++i) dispatch_semaphore_signal(places); std::sort(stood.begin(), stood.end());
      printf("%-46s %5.1f pictures a second, %5.2f ms a picture stood in commit\n", k.name, pictures * 1e3 / took, stood[stood.size() / 2]); }
  }
}

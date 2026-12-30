// tools/surfacelock: does IOSurfaceLock wait for the GPU? A command buffer works for about MS ms and then writes a number into every pixel of an IOSurface;
// the program commits it, waits until it is scheduled, locks the surface and looks at every pixel. macOS promises that the lock waits for the GPU
// (package/adreno840/SurfaceWrites.h). For each way: how many surfaces were not finished, when "scheduled" came, and how long the lock waited.
// surfacelock [MS [ROUNDS]]      the exit code adds up: 1 a surface was not finished, 2 a job saw what a lock for writing let in too early, 4 it could not run.
// NATIVE_METAL_DISABLE_CAPSYNC=1 shows what the first looks like.
// Build: clang++ -std=c++20 -O1 -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -framework Foundation -framework Metal -framework IOSurface surfacelock.mm
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <sys/sysctl.h>
#include <thread>
#include <vector>
static const char *kSource = R"(#include <metal_stdlib>
using namespace metal;
kernel void work(device float *o [[buffer(0)]], constant uint &n [[buffer(1)]], uint i [[thread_position_in_grid]]) { float x = i; for (uint k = 0; k < n; ++k) x = fract(x * 1.37f + 0.11f); o[i] = x; }
kernel void fill(texture2d<float, access::write> t [[texture(0)]], constant float4 &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) { t.write(c, at); }
kernel void take(texture2d<float, access::read> t [[texture(0)]], device uint *o [[buffer(0)]], uint2 at [[thread_position_in_grid]]) { o[at.y * 1024 + at.x] = pack_float_to_unorm4x8(t.read(at)); })";
enum { W = 1024, H = 768 };
static double now() { return double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6; }
static NSString *text(const char *name) { char out[512] = {}; size_t n = sizeof out - 1; return sysctlbyname(name, out, &n, nullptr, 0) ? @"(not in this kernel)" : @(out); }
static IOSurfaceRef surface() {
  return IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth : @(W), (id)kIOSurfaceHeight : @(H), (id)kIOSurfaceBytesPerElement : @4, (id)kIOSurfaceBytesPerRow : @(W * 4), (id)kIOSurfacePixelFormat : @((uint32_t)'BGRA')});
}
static uint32_t pixel(uint32_t n) { return 0xff000000u | (n * 2654435761u >> 8); }     // the number, as the GPU writes it
static size_t wrong(IOSurfaceRef s, uint32_t n) {
  size_t bad = 0; const char *base = (const char *)IOSurfaceGetBaseAddress(s); const size_t row = IOSurfaceGetBytesPerRow(s);
  for (int y = 0; y < H; ++y) { const uint32_t *p = (const uint32_t *)(base + y * row); for (int x = 0; x < W; ++x) bad += p[x] != pixel(n); }
  return bad;
}
int main(int argc, char **argv) {
  @autoreleasepool {
    const double ms = argc > 1 ? atof(argv[1]) : 15; const int rounds = argc > 2 ? atoi(argv[2]) : 40;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:@(kSource) options:nil error:&e]; if (!l) { NSLog(@"%@", e); return 4; }
    id<MTLComputePipelineState> work = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"work"] error:&e], fill = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"fill"] error:&e];
    id<MTLBuffer> o = [d newBufferWithLength:16384 * 4 options:MTLResourceStorageModePrivate];
    auto picture = [&](IOSurfaceRef s) { MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO]; t.usage = MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget; return [d newTextureWithDescriptor:t iosurface:s plane:0]; };
    __block double chip = 0;
    auto job = [&](id<MTLTexture> t, uint32_t n, uint32_t steps, bool drawn) {
      id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [c computeCommandEncoder];
      [x setComputePipelineState:work]; [x setBuffer:o offset:0 atIndex:0]; [x setBytes:&steps length:4 atIndex:1]; [x dispatchThreads:MTLSizeMake(16384, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
      const uint32_t v = pixel(n); const float color[4] = {float(v >> 16 & 255) / 255, float(v >> 8 & 255) / 255, float(v & 255) / 255, 1};
      if (t && !drawn) { [x setComputePipelineState:fill]; [x setTexture:t atIndex:0]; [x setBytes:color length:16 atIndex:0]; [x dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; }
      [x endEncoding];
      if (t && drawn) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(color[0], color[1], color[2], 1); [[c renderCommandEncoderWithDescriptor:p] endEncoding]; }
      return c; };
    double per = 0; for (int i = 0; i < 8; ++i) { id<MTLCommandBuffer> c = job(nil, 0, 20000, false); [c commit]; [c waitUntilCompleted]; per = (c.GPUEndTime - c.GPUStartTime) * 1e3 / 20000; }
    const uint32_t steps = uint32_t(ms / per); uint32_t n = 1; int all = 0;
    printf("jobs of %.0f ms; the kernel: %s\n", ms, text("debug.baldur_surface_locks").UTF8String);
    struct Way { const char *name; bool drawn, fresh, write, twice, threads; };
    const Way ways[] = {{"written, read lock", false, false, false, false, false}, {"drawn, read lock", true, false, false, false, false}, {"written, write lock", false, false, true, false, false},
                        {"two jobs, read lock", false, false, false, true, false}, {"a new surface each time", true, true, false, false, false}, {"four threads lock it", false, false, false, false, true}};
    for (const Way &w : ways) {
      IOSurfaceRef s = surface(); id<MTLTexture> t = picture(s); int bad = 0; size_t worst = 0; std::vector<double> said, locked, whole;
      for (int r = 0; r < rounds; ++r) @autoreleasepool {
        if (w.fresh) { t = nil; CFRelease(s); s = surface(); t = picture(s); }
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, nullptr); (void)wrong(s, 0); IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, nullptr);      // the old pixels are in the processor's cache
        id<MTLCommandBuffer> c = nil; if (w.twice) { c = job(t, ++n, steps / 2, w.drawn); [c commit]; }
        c = job(t, ++n, w.twice ? steps / 2 : steps, w.drawn); const double from = now(); [c commit]; [c waitUntilScheduled]; const double sched = now(); double got = sched; size_t off = 0;
        if (w.threads) { std::vector<std::thread> some; size_t offs[4] = {}; for (int i = 0; i < 4; ++i) some.emplace_back([&, i] { IOSurfaceLock(s, kIOSurfaceLockReadOnly, nullptr); if (!i) got = now(); offs[i] = wrong(s, n); IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, nullptr); });
          for (auto &x : some) x.join(); off = *std::max_element(offs, offs + 4); }
        else { const IOSurfaceLockOptions how = w.write ? 0 : kIOSurfaceLockReadOnly; IOSurfaceLock(s, how, nullptr); got = now(); off = wrong(s, n);
          if (w.write) memset(IOSurfaceGetBaseAddress(s), 0x5a, IOSurfaceGetAllocSize(s));
          IOSurfaceUnlock(s, how, nullptr); }
        [c waitUntilCompleted]; whole.push_back(now() - from);
        if (w.write) { const uint32_t *p = (const uint32_t *)IOSurfaceGetBaseAddress(s); size_t later = 0; IOSurfaceLock(s, kIOSurfaceLockReadOnly, nullptr); for (int i = 0; i < W * H; ++i) later += p[i] != 0x5a5a5a5a; IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, nullptr); off = std::max(off, later); }
        if (c.error) { printf("a job failed: %s\n", c.error.localizedDescription.UTF8String); ++bad; }
        bad += off != 0; worst = std::max(worst, off); said.push_back(sched - from); locked.push_back(got - sched);
      }
      auto mid = [](std::vector<double> v) { std::sort(v.begin(), v.end()); return v[v.size() / 2]; };
      printf("%-24s %3d of %d NOT finished (%zu pixels at most); scheduled after %5.2f ms, the lock took %5.2f ms, the job was done after %5.2f ms\n", w.name, bad, rounds, worst, mid(said), mid(locked), mid(whole));
      t = nil; CFRelease(s); all += bad;
    }
    // The other way round: the GPU reads the surface and the CPU wants to write into it. A lock for writing has to wait, or the job sees the new pixels.
    // A lock for reading need not.
    int late = 0;
    for (int write = 1; write >= 0; --write) { id<MTLComputePipelineState> take = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"take"] error:&e]; IOSurfaceRef s = surface();
      MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO]; td.usage = MTLTextureUsageShaderRead;
      id<MTLTexture> t = [d newTextureWithDescriptor:td iosurface:s plane:0]; id<MTLBuffer> seen = [d newBufferWithLength:W * H * 4 options:MTLResourceStorageModeShared]; int bad = 0; std::vector<double> locked;
      for (int r = 0; r < rounds; ++r) @autoreleasepool {
        IOSurfaceLock(s, 0, nullptr); memset(IOSurfaceGetBaseAddress(s), 0x11, IOSurfaceGetAllocSize(s)); IOSurfaceUnlock(s, 0, nullptr);
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> x = [c computeCommandEncoder]; [x setComputePipelineState:work]; [x setBuffer:o offset:0 atIndex:0]; [x setBytes:&steps length:4 atIndex:1];
        [x dispatchThreads:MTLSizeMake(16384, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [x setComputePipelineState:take]; [x setTexture:t atIndex:0]; [x setBuffer:seen offset:0 atIndex:0];
        [x dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [x endEncoding]; [c commit]; [c waitUntilScheduled]; const double from = now();
        const IOSurfaceLockOptions how = write ? 0 : kIOSurfaceLockReadOnly; IOSurfaceLock(s, how, nullptr); locked.push_back(now() - from); if (write) memset(IOSurfaceGetBaseAddress(s), 0x77, IOSurfaceGetAllocSize(s));
        IOSurfaceUnlock(s, how, nullptr); [c waitUntilCompleted];
        const uint32_t *p = (const uint32_t *)seen.contents; size_t off = 0; for (int i = 0; i < W * H; ++i) off += p[i] != 0x11111111; bad += off != 0; }
      std::sort(locked.begin(), locked.end()); printf("%-24s %3d of %d saw the pixels written later; the lock took %5.2f ms\n", write ? "read, write lock" : "read, read lock", bad, rounds, locked[locked.size() / 2]); late += bad; t = nil; CFRelease(s); }
    usleep(300000);
    printf("%s; afterwards: %s\n", all ? "NOT ALL FINISHED" : "all finished", text("debug.baldur_surface_locks").UTF8String);
    return (all != 0) + 2 * (late != 0);
  }
}

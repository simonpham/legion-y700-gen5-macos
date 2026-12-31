// tools/reusetest: a chain of compute steps, each reads what the one before wrote, and the last writes into memory that the first one used (Core Image's blurs do that).
// Every pixel says who wrote it, so a wrong one tells which step's work was lost.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal -framework IOSurface reusetest.mm -o reusetest
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <map>
#include <string>

int main(int argc, char **argv) {
    @autoreleasepool {
        id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil; const int rounds = argc > 1 ? atoi(argv[1]) : 20;
        id<MTLLibrary> l = [d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void step(texture2d<float, access::write> o [[texture(0)]], texture2d<float> t [[texture(1)]], constant float &n [[buffer(0)]], uint2 p [[thread_position_in_grid]], uint2 g [[threads_per_grid]]) { constexpr sampler s(coord::normalized); float4 v = t.sample(s, (float2(p) + 0.5) / float2(g)); o.write(float4(n, float(p.x), float(p.y), v.x), p); }" options:nil error:&e]; if (!l) { printf("%s\n", e.localizedDescription.UTF8String); return 1; }
        id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"step"] error:&e]; const int W[] = {322, 78, 16, 12, 128}, H = 128, steps = 5; int bad = 0;
        struct { const char *name; int where; bool reuse, apart; int second; } cases[] = {{"on surfaces, memory used again", 0, true, false}, {"on surfaces, each its own", 0, false, false}, {"on surfaces, used again, five command buffers", 0, true, true}, {"in a heap, memory used again", 1, true, false}, {"in a heap, each its own", 1, false, false}, {"on surfaces, read by a second texture", 0, false, false, 1}, {"on surfaces, read by one made first", 0, false, false, 2}, {"the same, five command buffers", 0, false, true, 2}, {"private, each its own", 2, false, false}, {"shared, each its own", 3, false, false}};
        for (const auto &c : cases) {
            std::map<std::string, long> wrong; long seen = 0; int badRounds = 0;
            for (int r = 0; r < rounds; ++r) { @autoreleasepool {
                NSMutableArray *t = [NSMutableArray array], *readers = [NSMutableArray array]; NSMutableArray *surf = [NSMutableArray array]; id<MTLHeap> heap = nil;
                if (c.where == 1) { MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.size = 8 << 20; hd.storageMode = MTLStorageModeShared; hd.hazardTrackingMode = MTLHazardTrackingModeTracked; heap = [d newHeapWithDescriptor:hd]; }
                for (int i = 0; i < steps; ++i) { MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:W[i] height:H mipmapped:NO]; td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; td.storageMode = c.where == 2 ? MTLStorageModePrivate : MTLStorageModeShared; id<MTLTexture> x = nil;
                    if (c.where == 0) { IOSurfaceRef s = nil; if (i == 4 && c.reuse) s = (__bridge IOSurfaceRef)surf[1]; else { const int w = i == 1 ? 128 : W[i]; s = (IOSurfaceRef)CFAutorelease(IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(H), (id)kIOSurfaceBytesPerElement: @8, (id)kIOSurfacePixelFormat: @('RGhA')})); } [surf addObject:(__bridge id)s];
                        // The reader's texture may only be read, the writer's is made for both: a driver may map the surface twice then.
                        MTLTextureDescriptor *rd = [td copy]; rd.usage = MTLTextureUsageShaderRead; id<MTLTexture> y = c.second == 2 ? [d newTextureWithDescriptor:rd iosurface:s plane:0] : nil; x = [d newTextureWithDescriptor:td iosurface:s plane:0]; if (c.second == 1) y = [d newTextureWithDescriptor:rd iosurface:s plane:0]; [readers addObject:y ?: x]; }
                    else if (c.where == 1) { if (i == 4 && c.reuse) [t[1] makeAliasable]; x = [heap newTextureWithDescriptor:td]; } else x = [d newTextureWithDescriptor:td];
                    if (!x) { printf("%s: no texture %d\n", c.name, i); return 1; } [t addObject:x]; }
                id<MTLBuffer> o = [d newBufferWithLength:128 * H * 8 options:0]; id<MTLCommandBuffer> cb = [q commandBuffer];
                for (int i = 0; i < steps; ++i) { id<MTLComputeCommandEncoder> k = [cb computeCommandEncoder]; const float n = i + 1; [k setComputePipelineState:ps]; [k setTexture:t[i] atIndex:0]; [k setTexture:c.where == 0 ? readers[i ? i - 1 : 4] : t[i ? i - 1 : 4] atIndex:1]; [k setBytes:&n length:4 atIndex:0]; [k dispatchThreads:MTLSizeMake(W[i], H, 1) threadsPerThreadgroup:MTLSizeMake(32, 8, 1)]; [k endEncoding]; if (c.apart) { [cb commit]; cb = [q commandBuffer]; } }
                if (c.where == 2) { id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:t[4] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(128, H, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:1024 * H]; [b endEncoding]; }
                [cb commit]; [cb waitUntilCompleted]; if (c.where != 2) [t[4] getBytes:o.contents bytesPerRow:1024 fromRegion:MTLRegionMake2D(0, 0, 128, H) mipmapLevel:0];
                const __fp16 *v = (const __fp16 *)o.contents; bool any = false; for (int y = 0; y < H; ++y) for (int x = 0; x < 128; ++x, v += 4) { ++seen; if (v[0] == 5 && v[1] == x && v[2] == y && v[3] == 4) continue; any = true; char s[80]; if (v[0] == 5) snprintf(s, sizeof s, "step 5 read step %g instead of 4", float(v[3])); else snprintf(s, sizeof s, "still the work of step %g", float(v[0])); if (v[0] == 5 && v[3] == 4) snprintf(s, sizeof s, "step 5 at another place"); ++wrong[s]; } 
                // What the processor reads of the steps in between: each was written and then read by the graphics chip.
                for (int i = 0; i < 4 && c.where != 2; ++i) { if (c.reuse && i == 1) continue; id<MTLBuffer> m = [d newBufferWithLength:W[i] * H * 8 options:0]; [t[i] getBytes:m.contents bytesPerRow:W[i] * 8 fromRegion:MTLRegionMake2D(0, 0, W[i], H) mipmapLevel:0]; const __fp16 *u = (const __fp16 *)m.contents; long off = 0; for (int y = 0; y < H; ++y) for (int x = 0; x < W[i]; ++x, u += 4) off += !(u[0] == i + 1 && u[1] == x && u[2] == y); if (off) { any = true; char s[80]; snprintf(s, sizeof s, "the processor reads step %d wrong", i + 1); wrong[s] += off + seen; } }
                badRounds += any; } }
            bad += badRounds != 0; printf("%-46s %2d of %d rounds wrong", c.name, badRounds, rounds); for (auto &[k, n] : wrong) if (n > seen / 2000) printf("; %s: %ld", k.c_str(), n); printf("\n");
        }
        printf("%s: %d of 10 ways wrong\n", d.name.UTF8String, bad); return bad != 0;
    }
}

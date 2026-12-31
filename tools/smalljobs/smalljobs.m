// smalljobs [ROUNDS]: how long tiny jobs take, one command buffer each: a clear of 64x64 (render) and a copy of 4 KiB (blit). For what the kernel adds to every job:
// time stamps (gpu-timeline=1, BACKLOG 209), locks, checks. Two ways: 3000 handed over at once (jobs a second), and one after the other (us from commit to the end).
// Median of ROUNDS. Build: xcrun clang -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o smalljobs smalljobs.m
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static double now(void) { return CFAbsoluteTimeGetCurrent(); }
static int less(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
int main(int c, char **v) { @autoreleasepool {
    int rounds = c > 1 ? atoi(v[1]) : 9; if (rounds < 1 || rounds > 99) rounds = 9;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueueWithMaxCommandBufferCount:64];
    id<MTLBuffer> a = [d newBufferWithLength:4096 options:MTLResourceStorageModePrivate], b = [d newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate;
    id<MTLTexture> p = [d newTextureWithDescriptor:t];
    id<MTLCommandBuffer> (^job)(int) = ^(int kind) { id<MTLCommandBuffer> k = [q commandBuffer];
        if (kind) { id<MTLBlitCommandEncoder> e = [k blitCommandEncoder]; [e copyFromBuffer:a sourceOffset:0 toBuffer:b destinationOffset:0 size:4096]; [e endEncoding]; }
        else { MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.colorAttachments[0].texture = p; r.colorAttachments[0].loadAction = MTLLoadActionClear;
               r.colorAttachments[0].storeAction = MTLStoreActionStore; [[k renderCommandEncoderWithDescriptor:r] endEncoding]; }
        [k commit]; return k; };
    for (int kind = 0; kind < 2; ++kind) { double many[99], one[99];
        for (int r = -1; r < rounds; ++r) { @autoreleasepool { double s = now(); id<MTLCommandBuffer> last; for (int i = 0; i < 3000; ++i) @autoreleasepool { last = job(kind); } [last waitUntilCompleted]; double m = 3000 / (now() - s);
            s = now(); for (int i = 0; i < 300; ++i) @autoreleasepool { [job(kind) waitUntilCompleted]; } double o = (now() - s) / 300 * 1e6; if (r >= 0) many[r] = m, one[r] = o; } }
        qsort(many, rounds, sizeof *many, less), qsort(one, rounds, sizeof *one, less);
        printf("%s: %.0f a second (%.0f to %.0f), one after the other %.1f us (%.1f to %.1f)\n", kind ? "copies" : "clears", many[rounds / 2], many[0], many[rounds - 1], one[rounds / 2], one[0], one[rounds - 1]); }
} return 0; }

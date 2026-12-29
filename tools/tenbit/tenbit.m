// tenbit: textures over the single planes of 10-bit video pictures, as the camera's photo pipeline makes them. 576 and 578: one sample in the upper ten bits of
// 16 (x420, xf20); 588 and 589: three samples in a 32-bit word (pf20, p420). For each: is there a texture, what does a shader read of samples the processor
// wrote, what lies in the plane after a clear, after a drawing in a part of it and after writes of a kernel. An Apple GPU gives the reference.
// clang -fobjc-arc -arch arm64 -mmacosx-version-min=26.0 -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo tenbit.m -o tenbit
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
enum { W = 192, H = 64 };
static NSString *kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "vertex float4 v(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }\n"
    "fragment float4 g(float4 p [[position]]) { return float4(p.x / 200, p.y / 70, 0, 1); }\n"
    "kernel void r(texture2d<float, access::read> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 i [[thread_position_in_grid]]) { o[i.y * 192 + i.x] = t.read(i); }\n"
    "kernel void w(texture2d<float, access::write> t [[texture(0)]], uint2 i [[thread_position_in_grid]]) { t.write(float4((i.x * 5 + i.y) % 1024 / 1023.0, (i.x + i.y * 7) % 1024 / 1023.0, 0, 1), i); }\n";
// the N-th 10-bit number of a row
static unsigned get(const uint8_t *row, unsigned n, bool packed) { return packed ? ((const uint32_t *)row)[n / 3] >> 10 * (n % 3) & 1023 : ((const uint16_t *)row)[n] >> 6; }
static void put(uint8_t *row, unsigned n, bool packed, unsigned v) {
    if (!packed) { ((uint16_t *)row)[n] = (uint16_t)(v << 6); return; }
    uint32_t *p = (uint32_t *)row + n / 3; *p = (*p & ~(1023u << 10 * (n % 3))) | v << 10 * (n % 3);
}
int main(void) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; NSError *e = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:kSource options:nil error:&e];
    if (!lib) { printf("no library: %s\n", e.description.UTF8String); return 1; }
    id<MTLComputePipelineState> rd = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"r"] error:&e], wr = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"w"] error:&e];
    const struct { int format, plane; const char *name; OSType surface; bool packed; } kinds[] = {
        {576, 0, "R10_X6 of x420", 'x420', false}, {578, 1, "RG10_X12 of x420", 'x420', false}, {576, 0, "R10_X6 of xf20", 'xf20', false}, {578, 1, "RG10_X12 of xf20", 'xf20', false},
        {588, 0, "R10_PACKED of pf20", 'pf20', true}, {589, 1, "RG10_PACKED of pf20", 'pf20', true}, {588, 0, "R10_PACKED of p420", 'p420', true}, {589, 1, "RG10_PACKED of p420", 'p420', true}};
    int bad = 0; fprintf(stderr, "%s\n", d.name.UTF8String);
    for (size_t i = 0; i < sizeof kinds / sizeof *kinds; ++i) { @try {
        const int per = kinds[i].plane ? 2 : 1, w = W / per, h = H / per; const bool packed = kinds[i].packed;
        printf("%d %s: ", kinds[i].format, kinds[i].name);
        CVPixelBufferRef b = NULL;
        CVPixelBufferCreate(NULL, W, H, kinds[i].surface, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}, &b);
        IOSurfaceRef io = b ? CVPixelBufferGetIOSurface(b) : NULL;
        if (!io) { printf("no picture of this kind\n"); continue; }
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:(MTLPixelFormat)kinds[i].format width:w height:h mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        id<MTLTexture> x = [d newTextureWithDescriptor:t iosurface:io plane:kinds[i].plane];
        MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
        p.vertexFunction = [lib newFunctionWithName:@"v"]; p.fragmentFunction = [lib newFunctionWithName:@"g"]; p.colorAttachments[0].pixelFormat = (MTLPixelFormat)kinds[i].format;
        id<MTLRenderPipelineState> s = [d newRenderPipelineStateWithDescriptor:p error:&e];
        printf("texture %s, pipeline %s\n", x ? "yes" : "NO", s ? "yes" : "NO");
        if (!x || !s) { ++bad; CVPixelBufferRelease(b); continue; }
        const size_t row = IOSurfaceGetBytesPerRowOfPlane(io, kinds[i].plane); const unsigned n = (unsigned)(w * per);
        uint8_t *at = NULL;
        IOSurfaceLock(io, 0, NULL); at = IOSurfaceGetBaseAddressOfPlane(io, kinds[i].plane);
        for (int y = 0; y < h; ++y) for (unsigned c = 0; c < n; ++c) put(at + y * row, c, packed, (c * 11 + (unsigned)y * 37) % 1024);
        IOSurfaceUnlock(io, 0, NULL);
        id<MTLBuffer> o = [d newBufferWithLength:W * H * 16 options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLComputeCommandEncoder> k = [c computeCommandEncoder];
        [k setComputePipelineState:rd]; [k setTexture:x atIndex:0]; [k setBuffer:o offset:0 atIndex:0];
        [k dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [k endEncoding]; [c commit]; [c waitUntilCompleted];
        int off = 0; float far = 0; const float *f = o.contents;
        for (int y = 0; y < h; ++y) for (unsigned m = 0; m < n; ++m) {
            const float want = (m * 11 + (unsigned)y * 37) % 1024 / 1023.f, is = f[(y * W + m / per) * 4 + m % per];
            const float away = fabsf(is - want); if (away > 0.0011f) ++off; if (away > far) far = away;
        }
        printf("  read: %d of %u samples wrong, farthest %.4f%s\n", off, n * h, far, c.error ? "  ERROR" : ""); bad += off != 0 || c.error;
        for (int pass = 0; pass < 3; ++pass) {
            c = [q commandBuffer];
            if (pass < 2) {
                MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
                r.colorAttachments[0].texture = x; r.colorAttachments[0].storeAction = MTLStoreActionStore;
                r.colorAttachments[0].loadAction = pass ? MTLLoadActionLoad : MTLLoadActionClear; r.colorAttachments[0].clearColor = MTLClearColorMake(0.25, 0.75, 0, 1);
                id<MTLRenderCommandEncoder> z = [c renderCommandEncoderWithDescriptor:r];
                if (pass) { [z setScissorRect:(MTLScissorRect){10, 5, 41, 17}]; [z setRenderPipelineState:s]; [z drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
                [z endEncoding];
            } else {
                k = [c computeCommandEncoder]; [k setComputePipelineState:wr]; [k setTexture:x atIndex:0];
                [k dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [k endEncoding];
            }
            [c commit]; [c waitUntilCompleted];
            IOSurfaceLock(io, kIOSurfaceLockReadOnly, NULL); at = IOSurfaceGetBaseAddressOfPlane(io, kinds[i].plane);
            off = 0; unsigned most = 0;
            for (int y = 0; y < h; ++y) for (unsigned m = 0; m < n; ++m) {
                const int px = (int)m / per, ch = (int)m % per; float want = ch ? 0.75f : 0.25f;
                if (pass == 1 && px >= 10 && px < 51 && y >= 5 && y < 22) want = ch ? (y + .5f) / 70 : (px + .5f) / 200;
                if (pass == 2) want = (ch ? (px + y * 7) % 1024 : (px * 5 + y) % 1024) / 1023.f;
                const unsigned away = (unsigned)abs((int)get(at + y * row, m, packed) - (int)lroundf(want * 1023));
                off += away > 1; if (away > most) most = away;
            }
            IOSurfaceUnlock(io, kIOSurfaceLockReadOnly, NULL);
            printf("  %-22s %d of %u samples wrong, farthest %u of 1023%s\n", pass == 0 ? "clear:" : pass == 1 ? "a part drawn over it:" : "kernel writes:", off, n * h, most, c.error ? "  ERROR" : "");
            bad += off != 0 || c.error;
        }
        CVPixelBufferRelease(b);
    } @catch (NSException *x) { printf("exception %s\n", x.reason.UTF8String); ++bad; } fflush(stdout); }
    printf("tenbit: %d wrong\n", bad); return bad != 0;
} }

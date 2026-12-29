// planartest: can programs draw into two-plane video pictures? Camera recordings do (cameracaptured, FigColorCube, VideoStabilization). For each of the
// formats a pipeline, and for the two that belong to a camera's surfaces (540, 543) five passes, with a checksum of what lies in both planes afterwards:
// one colour, a gradient, the gradient in half of the picture over a clear colour, over what was there, and a clear alone. An Apple GPU gives the reference:
// run it on a Mac and compare the lines. Reading such a texture in a shader is tried too.
// planartest FILE also writes all planes into FILE; compare.py APPLE OURS says by how much single samples differ.
// clang -fobjc-arc -arch arm64 -mmacosx-version-min=14 -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo planartest.m -o planartest
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
enum { W = 256, H = 128 };
static NSString *kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "vertex float4 v(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }\n"
    "fragment float4 f() { return float4(0.75, 0.5, 0.25, 1); }\n"      // Cr, Y, Cb
    "fragment float4 g(float4 p [[position]]) { return float4(p.x / 256, (p.x + p.y) / 384, p.y / 128, 1); }\n"
    "kernel void r(texture2d<float, access::read> t [[texture(0)]], device float4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = t.read(uint2(i * 50 + 4, i * 25 + 4)); }\n";
static FILE *gPlanes;
static uint32_t sum(IOSurfaceRef io, int plane, int bytes, int *first) {
    IOSurfaceLock(io, kIOSurfaceLockReadOnly, NULL);
    const uint8_t *b = IOSurfaceGetBaseAddressOfPlane(io, plane);
    const size_t row = IOSurfaceGetBytesPerRowOfPlane(io, plane), used = W * bytes, rows = plane ? H / 2 : H;       // both planes have as many bytes a row
    uint32_t h = 2166136261u;
    for (size_t y = 0; y < rows; ++y) for (size_t x = 0; x < used; ++x) h = (h ^ b[y * row + x]) * 16777619u;
    for (size_t y = 0; gPlanes && y < rows; ++y) fwrite(b + y * row, 1, used, gPlanes);
    first[0] = bytes == 1 ? b[4] : ((const uint16_t *)b)[4] >> 6; first[1] = bytes == 1 ? b[5] : ((const uint16_t *)b)[5] >> 6;
    IOSurfaceUnlock(io, kIOSurfaceLockReadOnly, NULL);
    return h;
}
int main(int argc, char **argv) { @autoreleasepool {
    if (argc > 1) gPlanes = fopen(argv[1], "wb");
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> q = [d newCommandQueue];
    NSError *e = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:kSource options:nil error:&e];
    if (!lib) { printf("no library: %s\n", e.description.UTF8String); return 1; }
    const struct { int format; const char *name; OSType surface; int bytes; } kinds[] = {
        {540, "RGB8_420_2P", '420v', 1}, {543, "RGB10_420_2P", 'x420', 2}, {541, "RGB8_422_2P", 0, 0}, {542, "RGB8_444_2P", 0, 0}, {544, "RGB10_422_2P", 0, 0},
        {545, "RGB10_444_2P", 0, 0}, {546, "RGB10_420_2P_PACKED", 0, 0}, {588, "R10Unorm_PACKED", 0, 0}, {589, "RG10Unorm_PACKED", 0, 0}};
    const char *passes[] = {"one colour", "gradient", "half, over a clear", "half, over the picture", "clear alone"};
    int bad = 0;
    fprintf(stderr, "%s\n", d.name.UTF8String);
    for (size_t i = 0; i < sizeof kinds / sizeof *kinds; ++i) { @try {
        id<MTLRenderPipelineState> s[2];
        for (int k = 0; k < 2; ++k) {
            MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
            p.vertexFunction = [lib newFunctionWithName:@"v"]; p.fragmentFunction = [lib newFunctionWithName:k ? @"g" : @"f"];
            p.colorAttachments[0].pixelFormat = (MTLPixelFormat)kinds[i].format;
            s[k] = [d newRenderPipelineStateWithDescriptor:p error:&e];
        }
        printf("%d %s: pipeline %s\n", kinds[i].format, kinds[i].name, s[0] && s[1] ? "yes" : "NO");
        if (!s[0] || !s[1]) { ++bad; continue; }
        if (!kinds[i].surface) continue;
        CVPixelBufferRef b = NULL;
        CVPixelBufferCreate(NULL, W, H, kinds[i].surface, (__bridge CFDictionaryRef)@{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}, &b);
        IOSurfaceRef io = CVPixelBufferGetIOSurface(b);
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:(MTLPixelFormat)kinds[i].format width:W height:H mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> x = [d newTextureWithDescriptor:t iosurface:io plane:0];
        if (!x) { printf("  no texture\n"); ++bad; continue; }
        for (int k = 0; k < 5; ++k) {
            MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
            r.colorAttachments[0].texture = x; r.colorAttachments[0].storeAction = MTLStoreActionStore;
            r.colorAttachments[0].loadAction = k == 3 ? MTLLoadActionLoad : MTLLoadActionClear; r.colorAttachments[0].clearColor = MTLClearColorMake(0.2, 0.6, 0.9, 1);
            id<MTLCommandBuffer> c = [q commandBuffer];
            id<MTLRenderCommandEncoder> n = [c renderCommandEncoderWithDescriptor:r];
            if (k == 2 || k == 3) [n setScissorRect:k == 2 ? (MTLScissorRect){0, 0, W / 2, H} : (MTLScissorRect){100, 40, 60, 50}];
            [n setRenderPipelineState:s[k == 1 || k == 2]];
            if (k != 4) [n drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [n endEncoding]; [c commit]; [c waitUntilCompleted];
            int y[2], u[2];
            const uint32_t a = sum(io, 0, kinds[i].bytes, y), z = sum(io, 1, kinds[i].bytes, u);
            printf("  %-24s Y %4d  Cb %4d  Cr %4d  planes %08x %08x%s\n", passes[k], y[0], u[0], u[1], a, z, c.error ? "  ERROR" : "");
            if (c.error) ++bad;
        }
        id<MTLComputePipelineState> r = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"r"] error:&e];
        id<MTLBuffer> o = [d newBufferWithLength:64 options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> c = [q commandBuffer];
        id<MTLComputeCommandEncoder> n = [c computeCommandEncoder];
        [n setComputePipelineState:r]; [n setTexture:x atIndex:0]; [n setBuffer:o offset:0 atIndex:0];
        [n dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)]; [n endEncoding]; [c commit]; [c waitUntilCompleted];
        const float *p = o.contents;
        printf("  read: %.2f %.2f %.2f %.2f\n", p[0], p[1], p[2], p[3]);
        CVPixelBufferRelease(b);
    } @catch (NSException *x) { printf("%d %s: exception %s\n", kinds[i].format, kinds[i].name, x.reason.UTF8String); ++bad; } fflush(stdout); }
    if (gPlanes) fclose(gPlanes);
    printf("%d wrong\n", bad); return bad != 0;
} }

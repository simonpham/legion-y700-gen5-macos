// tools/nopicture: passes that draw into no picture at all. A program gives them only a size and a number of samples, and the pixel program writes into a
// buffer or a texture: Godot sorts its lights into cells that way, others count what covers what. Prints one line per case; the lines must be the same as
// on Apple's driver (apple.txt). Build: xcrun clang -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal; codesign -s - -f
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float4 at [[position]]; uint which [[flat]]; };\n"
"vertex V v(uint i [[vertex_id]], uint n [[instance_id]], constant float4 *box [[buffer(0)]]) {\n"
"  float2 c[6] = {{0,0},{1,0},{0,1},{0,1},{1,0},{1,1}}; float4 b = box[n]; float2 p = mix(b.xy, b.zw, c[i]);\n"
"  return { float4(p.x*2-1, 1-p.y*2, 0.25 + 0.1*n, 1), n }; }\n"
"fragment void count(V in [[stage_in]], device atomic_uint *cells [[buffer(0)]], constant uint2 &size [[buffer(1)]]) {\n"
"  uint2 p = uint2(in.at.xy); atomic_fetch_add_explicit(&cells[p.y*size.x+p.x], 1u << (8*in.which), memory_order_relaxed); }\n"
"[[early_fragment_tests]] fragment void bits(V in [[stage_in]], device atomic_uint *cells [[buffer(0)]], constant uint2 &size [[buffer(1)]]) {\n"
"  uint2 p = uint2(in.at.xy)/32; atomic_fetch_or_explicit(&cells[p.y*size.x+p.x], 1u << in.which, memory_order_relaxed); }\n"
"fragment void mask(V in [[stage_in]], uint m [[sample_mask]], device atomic_uint *cells [[buffer(0)]], constant uint2 &size [[buffer(1)]]) {\n"
"  uint2 p = uint2(in.at.xy); atomic_fetch_add_explicit(&cells[p.y*size.x+p.x], popcount(m) << (8*in.which), memory_order_relaxed); }\n"
"fragment void paint(V in [[stage_in]], texture2d<float, access::write> to [[texture(0)]]) { to.write(float4(in.which+1, in.at.xy, 1), uint2(in.at.xy)); }\n"
"fragment float4 back(V in [[stage_in]], device const uint *cells [[buffer(0)]], constant uint2 &size [[buffer(1)]]) {\n"
"  uint2 p = uint2(in.at.xy); return float4(cells[p.y*size.x+p.x] & 0xff, (cells[p.y*size.x+p.x] >> 8) & 0xff, 0, 255) / 255; }\n";
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static id<MTLLibrary> lib;
static unsigned sum(const void *p, size_t n) { unsigned h = 2166136261u; const uint8_t *b = p; for (size_t i = 0; i < n; i++) h = (h ^ b[i]) * 16777619u; return h; }
static id<MTLRenderPipelineState> pipeline(NSString *f, NSUInteger samples, MTLPixelFormat color) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [lib newFunctionWithName:@"v"]; d.fragmentFunction = [lib newFunctionWithName:f];
    d.rasterSampleCount = samples; d.colorAttachments[0].pixelFormat = color; NSError *e = nil; id<MTLRenderPipelineState> s = [dev newRenderPipelineStateWithDescriptor:d error:&e];
    if (!s) printf("   no pipeline %s: %s\n", f.UTF8String, e.localizedDescription.UTF8String); return s; }
static void run(const char *name, NSString *f, uint32_t w, uint32_t h, NSUInteger samples, BOOL cut, BOOL see, BOOL then) {
    uint32_t size[2] = {w, h}; const float box[4][4] = {{0, 0, 1, 1}, {0.103f, 0.207f, 0.611f, 0.853f}, {0.402f, 0.109f, 0.907f, 0.503f}, {0.75f, 0.6f, 0.76f, 0.99f}};
    id<MTLBuffer> cells = [dev newBufferWithLength:w * h * 4 options:MTLResourceStorageModeShared], seen = [dev newBufferWithLength:64 options:MTLResourceStorageModeShared];
    memset(cells.contents, 0, cells.length); memset(seen.contents, 0, 64);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:w height:h mipmapped:NO];
    td.usage = MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModeShared; id<MTLTexture> to = [dev newTextureWithDescriptor:td];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.renderTargetWidth = w; rp.renderTargetHeight = h; rp.defaultRasterSampleCount = samples; if (see) rp.visibilityResultBuffer = seen;
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp]; id<MTLRenderPipelineState> ps = pipeline(f, samples, MTLPixelFormatInvalid);
    if (!e || !ps) { printf("%-44s no encoder: %s\n", name, cb.error.localizedDescription.UTF8String); if (e) [e endEncoding]; return; }
    [e setRenderPipelineState:ps]; [e setVertexBytes:box length:sizeof box atIndex:0]; [e setFragmentBuffer:cells offset:0 atIndex:0]; [e setFragmentBytes:size length:8 atIndex:1]; [e setFragmentTexture:to atIndex:0];
    if (cut) [e setScissorRect:(MTLScissorRect){w / 4 + 1, h / 4 + 1, w / 2 + 1, h / 3 + 1}];
    if (see) [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:8];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:4]; [e endEncoding];
    id<MTLTexture> pic = nil;
    if (then) {   // the next pass of the same job shows what the first one counted
        td.pixelFormat = MTLPixelFormatRGBA8Unorm; td.usage = MTLTextureUsageRenderTarget; pic = [dev newTextureWithDescriptor:td];
        MTLRenderPassDescriptor *r2 = [MTLRenderPassDescriptor renderPassDescriptor]; r2.colorAttachments[0].texture = pic; r2.colorAttachments[0].loadAction = MTLLoadActionClear; r2.colorAttachments[0].storeAction = MTLStoreActionStore;
        e = [cb renderCommandEncoderWithDescriptor:r2]; [e setRenderPipelineState:pipeline(@"back", 1, MTLPixelFormatRGBA8Unorm)]; [e setVertexBytes:box length:sizeof box atIndex:0]; [e setFragmentBuffer:cells offset:0 atIndex:0];
        [e setFragmentBytes:size length:8 atIndex:1]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:1]; [e endEncoding]; }
    [cb commit]; [cb waitUntilCompleted];
    uint32_t *c = cells.contents;   // with several samples Apple's chip runs the pixel program once for each, others once a pixel: only whether it ran counts then
    if (samples > 1 && ![f isEqual:@"bits"]) for (size_t i = 0; i < (size_t)w * h; i++) for (int k = 0; k < 4; k++) if ((c[i] >> 8 * k) & 255) c[i] = (c[i] & ~(255u << 8 * k)) | 1u << 8 * k;
    unsigned long long total[4] = {0}; unsigned most = 0; for (size_t i = 0; i < (size_t)w * h; i++) for (int k = 0; k < 4; k++) { unsigned v = (c[i] >> 8 * k) & 255; total[k] += v; if (v > most) most = v; }
    unsigned s = sum(c, w * h * 4); NSMutableData *px = [NSMutableData dataWithLength:w * h * 16];
    if (then) [pic getBytes:px.mutableBytes bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0]; else [to getBytes:px.mutableBytes bytesPerRow:w * 16 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    printf("%-44s %s sum %08x  per box %llu %llu %llu %llu  most %u  seen %llu  picture %08x\n", name, cb.status == MTLCommandBufferStatusCompleted ? "done" : cb.error.localizedDescription.UTF8String, s, total[0], total[1],
           total[2], total[3], most, ((uint64_t *)seen.contents)[1], sum(px.bytes, px.length)); }
int main(void) { @autoreleasepool {
    dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError *e = nil; lib = [dev newLibraryWithSource:kSource options:nil error:&e]; if (!lib) { printf("%s\n", e.localizedDescription.UTF8String); return 1; }
    printf("%s\n", dev.name.UTF8String);
    run("count each pixel, 320 x 180", @"count", 320, 180, 1, NO, NO, NO); run("count each pixel, 1 x 1", @"count", 1, 1, 1, NO, NO, NO); run("count each pixel, 1999 x 1251", @"count", 1999, 1251, 1, NO, NO, NO);
    run("count each pixel, cut", @"count", 640, 360, 1, YES, NO, NO); run("count each pixel, asked how many", @"count", 640, 360, 1, NO, YES, NO); run("count, then show it", @"count", 640, 360, 1, NO, NO, YES);
    run("cells of 32 x 32, early tests", @"bits", 1152, 648, 1, NO, NO, NO); run("cells of 32 x 32, 4 samples", @"bits", 1152, 648, 4, NO, NO, NO); run("cells of 32 x 32, 4 samples, cut", @"bits", 1152, 648, 4, YES, NO, NO);
    run("count each pixel, 2 samples", @"count", 640, 360, 2, NO, NO, NO); run("count each pixel, 4 samples", @"count", 640, 360, 4, NO, YES, NO); run("count each pixel, 4 samples, cut", @"count", 640, 360, 4, YES, NO, NO);
    run("covered samples, 1", @"mask", 333, 222, 1, NO, NO, NO); run("covered samples, 2", @"mask", 333, 222, 2, NO, NO, NO); run("covered samples, 4", @"mask", 333, 222, 4, NO, YES, NO); run("paint a texture", @"paint", 640, 360, 1, NO, NO, NO);
    run("paint a texture, 4 samples", @"paint", 640, 360, 4, NO, NO, NO); } }

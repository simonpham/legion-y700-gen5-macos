// tools/storagetest: does a render target hold the same pixels for the processor and the graphics chip, whatever its storage mode? Upload (whole, then a part),
// a clear, a draw over a part, a compute write, the picture of a pass with four samples, each read back with getBytes and by a shader that sees plain integers
// (a view in another format of the same size), in shared, managed and private textures and in those of a heap. A driver may store
// such a texture compressed; nobody may notice. Every step is computed here as well. Exit 0: all right.
// Build: xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal storagetest.mm -o storagetest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
struct Format { const char *name; MTLPixelFormat format; unsigned bytes; bool isInt; };
static const Format kFormats[] = {
    {"rgba8", MTLPixelFormatRGBA8Unorm, 4, false}, {"bgra8", MTLPixelFormatBGRA8Unorm, 4, false}, {"rgba8 srgb", MTLPixelFormatRGBA8Unorm_sRGB, 4, false},
    {"rgb10a2", MTLPixelFormatRGB10A2Unorm, 4, false}, {"bgr10a2", MTLPixelFormatBGR10A2Unorm, 4, false}, {"rg11b10f", MTLPixelFormatRG11B10Float, 4, false},
    {"rgba16f", MTLPixelFormatRGBA16Float, 8, false}, {"rg16f", MTLPixelFormatRG16Float, 4, false}, {"r32f", MTLPixelFormatR32Float, 4, false},
    {"rgba32f", MTLPixelFormatRGBA32Float, 16, false}, {"r8", MTLPixelFormatR8Unorm, 1, false}, {"rg8", MTLPixelFormatRG8Unorm, 2, false},
    {"r16f", MTLPixelFormatR16Float, 2, false}, {"r16u", MTLPixelFormatR16Uint, 2, true}, {"r32u", MTLPixelFormatR32Uint, 4, true}, {"rgba8u", MTLPixelFormatRGBA8Uint, 4, true}};
static id<MTLDevice> gDev; static id<MTLCommandQueue> gQueue; static id<MTLLibrary> gLib;
static id<MTLComputePipelineState> compute(NSString *n) { NSError *e = nil; id<MTLComputePipelineState> p = [gDev newComputePipelineStateWithFunction:[gLib newFunctionWithName:n] error:&e]; if (!p) printf("no %s: %s\n", n.UTF8String, e.localizedDescription.UTF8String), exit(2); return p; }
using Bytes = std::vector<uint8_t>;
// Floats that are neither NaN nor so small that a chip may take them for zero.
static void ordinary(const Format &f, uint8_t *b, size_t n)
{
    if (f.format == MTLPixelFormatRG11B10Float) for (size_t i = 0; i + 4 <= n; i += 4) { uint32_t v; memcpy(&v, b + i, 4); v = (v & 0x3f) | 12u << 6 | (v & 0x3f00) << 3 | 13u << 17 | (v >> 24 & 31) << 22 | 11u << 27; memcpy(b + i, &v, 4); }
    else if (f.format == MTLPixelFormatRGBA16Float || f.format == MTLPixelFormatRG16Float || f.format == MTLPixelFormatR16Float) for (size_t i = 1; i < n; i += 2) b[i] = 0x20 | (b[i] & 0x1f);
    else if (f.format == MTLPixelFormatR32Float || f.format == MTLPixelFormatRGBA32Float) for (size_t i = 3; i < n; i += 4) b[i] = 0x38 | (b[i] & 7);
}
static Bytes pattern(const Format &f, unsigned w, unsigned h, unsigned seed)
{
    Bytes b(size_t(w) * h * f.bytes); for (size_t i = 0; i < b.size(); ++i) b[i] = uint8_t((i * 7 + seed * 31 + (i / (w * f.bytes)) * 13) & 0x3f);
    ordinary(f, b.data(), b.size()); return b;
}
// What a shader sees, as bits of the same size: through the integer view, texel by texel.
static Bytes byShader(id<MTLTexture> t, const Format &f)
{
    const MTLPixelFormat as = f.bytes == 1 ? MTLPixelFormatR8Uint : f.bytes == 2 ? MTLPixelFormatR16Uint : f.bytes == 4 ? MTLPixelFormatR32Uint : f.bytes == 8 ? MTLPixelFormatRG32Uint : MTLPixelFormatRGBA32Uint;
    id<MTLTexture> v = t.pixelFormat == as ? t : [t newTextureViewWithPixelFormat:as]; const size_t n = t.width * t.height;
    id<MTLBuffer> out = [gDev newBufferWithLength:n * 16 options:MTLResourceStorageModeShared]; static id<MTLComputePipelineState> p = compute(@"take");
    id<MTLCommandBuffer> c = [gQueue commandBuffer]; id<MTLComputeCommandEncoder> e = [c computeCommandEncoder]; [e setComputePipelineState:p]; [e setTexture:v atIndex:0]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(t.width, t.height, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; [c commit]; [c waitUntilCompleted];
    Bytes b(n * f.bytes); for (size_t i = 0; i < n; ++i) memcpy(&b[i * f.bytes], (const uint8_t *)out.contents + i * 16, f.bytes); return b;
}
// The processor cannot reach a private texture: there the same steps go through a buffer, with rows of 256 bytes' multiples.
static void copy(id<MTLTexture> t, const Format &f, MTLRegion r, uint8_t *bytes, bool in)
{
    const size_t row = (r.size.width * f.bytes + 255) & ~size_t(255), h = r.size.height; id<MTLBuffer> b = [gDev newBufferWithLength:row * h options:MTLResourceStorageModeShared];
    if (in) for (size_t y = 0; y < h; ++y) memcpy((uint8_t *)b.contents + y * row, bytes + y * r.size.width * f.bytes, r.size.width * f.bytes);
    id<MTLCommandBuffer> c = [gQueue commandBuffer]; id<MTLBlitCommandEncoder> e = [c blitCommandEncoder];
    if (in) [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * h sourceSize:r.size toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:r.origin];
    else [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:r.origin sourceSize:r.size toBuffer:b destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * h];
    [e endEncoding]; [c commit]; [c waitUntilCompleted];
    if (!in) for (size_t y = 0; y < h; ++y) memcpy(bytes + y * r.size.width * f.bytes, (const uint8_t *)b.contents + y * row, r.size.width * f.bytes);
}
static void put(id<MTLTexture> t, const Format &f, MTLRegion r, Bytes b)
{
    if (t.storageMode == MTLStorageModePrivate) copy(t, f, r, b.data(), true); else [t replaceRegion:r mipmapLevel:0 withBytes:b.data() bytesPerRow:r.size.width * f.bytes];
}
static Bytes byProcessor(id<MTLTexture> t, const Format &f, MTLRegion r)
{
    if (t.storageMode == MTLStorageModePrivate) { Bytes b(r.size.width * r.size.height * f.bytes); copy(t, f, r, b.data(), false); return b; }
    if (t.storageMode == MTLStorageModeManaged) { id<MTLCommandBuffer> c = [gQueue commandBuffer]; id<MTLBlitCommandEncoder> e = [c blitCommandEncoder]; [e synchronizeResource:t]; [e endEncoding]; [c commit]; [c waitUntilCompleted]; }
    Bytes b(r.size.width * r.size.height * f.bytes); [t getBytes:b.data() bytesPerRow:r.size.width * f.bytes fromRegion:r mipmapLevel:0]; return b;
}
// The bytes of a texel with these colours: what a pass with four samples leaves where nothing (whole) or two of four samples (!whole) were painted black.
static Bytes texel(const Format &f, bool whole, float colour[4])
{
    const unsigned h = whole ? 1 : 2; Bytes b(f.bytes); const auto w32 = [&](uint32_t v) { memcpy(b.data(), &v, 4); };
    static const uint16_t kHalf[2][4] = {{0x3800, 0x3400, 0x3000, 0x3c00}, {0x3400, 0x3000, 0x2c00, 0x3c00}}; const float full[4] = {0.5f, 0.25f, 0.125f, 1}; memcpy(colour, full, 16);
    switch (f.format) {
    case MTLPixelFormatRGBA8Unorm: case MTLPixelFormatBGRA8Unorm: case MTLPixelFormatR8Unorm: case MTLPixelFormatRG8Unorm: {
        const unsigned c[4] = {64, 128, 192, 255}; for (int i = 0; i < 4; ++i) colour[i] = c[i] / 255.0f; const bool swap = f.format == MTLPixelFormatBGRA8Unorm;
        for (unsigned i = 0; i < f.bytes; ++i) { const unsigned from = swap && i < 3 ? 2 - i : i; b[i] = uint8_t(from == 3 ? 255 : c[from] / h); } break; }
    case MTLPixelFormatRGB10A2Unorm: case MTLPixelFormatBGR10A2Unorm: {
        const unsigned c[3] = {256, 512, 768}; for (int i = 0; i < 3; ++i) colour[i] = c[i] / 1023.0f; const bool swap = f.format == MTLPixelFormatBGR10A2Unorm;
        w32(c[swap ? 2 : 0] / h | c[1] / h << 10 | c[swap ? 0 : 2] / h << 20 | 3u << 30); break; }
    case MTLPixelFormatRG11B10Float: w32((15u - h) << 6 | (14u - h) << 17 | (13u - h) << 27); break;
    case MTLPixelFormatRGBA16Float: case MTLPixelFormatRG16Float: case MTLPixelFormatR16Float: memcpy(b.data(), kHalf[h - 1], f.bytes); break;
    case MTLPixelFormatR32Float: case MTLPixelFormatRGBA32Float: { float v[4] = {0.5f / h, 0.25f / h, 0.125f / h, 1}; memcpy(b.data(), v, f.bytes); break; }
    default: b.clear();
    }
    return b;
}
int main()
{
    @autoreleasepool {
        setvbuf(stdout, nullptr, _IOLBF, 0); gDev = MTLCreateSystemDefaultDevice(); gQueue = [gDev newCommandQueue]; NSError *e = nil;
        gLib = [gDev newLibraryWithSource:@R"(#include <metal_stdlib>
using namespace metal;
kernel void take(texture2d<uint, access::read> t [[texture(0)]], device uint4 *o [[buffer(0)]], uint2 at [[thread_position_in_grid]]) { o[at.y * t.get_width() + at.x] = t.read(at); }
kernel void put(texture2d<uint, access::write> t [[texture(0)]], constant uint4 &c [[buffer(0)]], uint2 at [[thread_position_in_grid]]) { t.write(c, at + uint2(3, 5)); }
struct V { float4 at [[position]]; };
vertex V corner(uint v [[vertex_id]]) { return {float4(float2(v & 1, v >> 1) * 4 - 1, 0, 1)}; }
fragment float4 half_(V v [[stage_in]]) { return 0.0; }
struct S { float4 c [[color(0)]]; uint m [[sample_mask]]; };
fragment S two(V v [[stage_in]]) { return {float4(0, 0, 0, 1), 6}; }
fragment uint4 none(V v [[stage_in]]) { return 0u; })" options:nil error:&e];
        if (!gLib) { printf("%s\n", e.localizedDescription.UTF8String); return 2; }
        static const struct { const char *name; MTLStorageMode mode; } kModes[] = {{"shared", MTLStorageModeShared}, {"managed", MTLStorageModeManaged}, {"private", MTLStorageModePrivate}, {"heap", MTLStorageModePrivate}};
        static const unsigned kSizes[][2] = {{64, 64}, {257, 131}, {1280, 720}}; unsigned cases = 0, wrong = 0, of[4][2] = {};
        for (const auto &mode : kModes) for (const Format &f : kFormats) for (const auto &size : kSizes) @autoreleasepool {
            const unsigned w = size[0], h = size[1];
            MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f.format width:w height:h mipmapped:NO]; d.storageMode = mode.mode;
            const bool write = f.format != MTLPixelFormatRGBA8Unorm_sRGB || [gDev supportsFamily:MTLGPUFamilyApple2];
            d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsagePixelFormatView | (write ? MTLTextureUsageShaderWrite : 0);
            id<MTLTexture> t; std::string bad;
            if (!strcmp(mode.name, "heap")) {
                MTLHeapDescriptor *hd = [MTLHeapDescriptor new]; hd.storageMode = mode.mode; hd.hazardTrackingMode = MTLHazardTrackingModeTracked; hd.size = [gDev heapTextureSizeAndAlignWithDescriptor:d].size * 2 + 65536; t = [[gDev newHeapWithDescriptor:hd] newTextureWithDescriptor:d];
            } else t = [gDev newTextureWithDescriptor:d];
            if (!t) { printf("%s %s %ux%u: no texture\n", mode.name, f.name, w, h); ++cases, ++wrong; continue; }
            Bytes want = pattern(f, w, h, 1); const MTLRegion all = MTLRegionMake2D(0, 0, w, h), part = MTLRegionMake2D(17, 9, 29, 33);
            const auto check = [&](const char *step) {
                if (byShader(t, f) != want) bad += std::string(" ") + step + ":shader";
                if (byProcessor(t, f, all) != want) bad += std::string(" ") + step + ":getBytes";
                Bytes some(part.size.width * part.size.height * f.bytes);
                for (unsigned y = 0; y < part.size.height; ++y) memcpy(&some[y * part.size.width * f.bytes], &want[((y + part.origin.y) * w + part.origin.x) * f.bytes], part.size.width * f.bytes);
                if (byProcessor(t, f, part) != some) bad += std::string(" ") + step + ":part";
            };
            put(t, f, all, want); check("upload");
            { Bytes p = pattern(f, unsigned(part.size.width), unsigned(part.size.height), 2); put(t, f, part, p);
              for (unsigned y = 0; y < part.size.height; ++y) memcpy(&want[((y + part.origin.y) * w + part.origin.x) * f.bytes], &p[y * part.size.width * f.bytes], part.size.width * f.bytes); check("part"); }
            {   // A draw that sets a corner to zero, over what is there.
                MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; r.vertexFunction = [gLib newFunctionWithName:@"corner"]; r.fragmentFunction = [gLib newFunctionWithName:f.isInt ? @"none" : @"half_"];
                r.colorAttachments[0].pixelFormat = f.format; id<MTLRenderPipelineState> p = [gDev newRenderPipelineStateWithDescriptor:r error:&e];
                if (!p) bad += " no-pipeline"; else {
                    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionLoad; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                    id<MTLCommandBuffer> c = [gQueue commandBuffer]; id<MTLRenderCommandEncoder> x = [c renderCommandEncoderWithDescriptor:rp]; [x setRenderPipelineState:p]; [x setScissorRect:MTLScissorRect{5, 7, 21, 40}];
                    [x drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [x endEncoding]; [c commit]; [c waitUntilCompleted];
                    for (unsigned y = 7; y < 47; ++y) memset(&want[(y * w + 5) * f.bytes], 0, 21 * f.bytes);
                    check("draw"); }
            }
            if (write) {    // A shader that writes through the integer view, then the processor again, then the shader.
                const MTLPixelFormat as = f.bytes == 1 ? MTLPixelFormatR8Uint : f.bytes == 2 ? MTLPixelFormatR16Uint : f.bytes == 4 ? MTLPixelFormatR32Uint : f.bytes == 8 ? MTLPixelFormatRG32Uint : MTLPixelFormatRGBA32Uint;
                id<MTLTexture> v = f.format == as ? t : [t newTextureViewWithPixelFormat:as]; static id<MTLComputePipelineState> writer = compute(@"put"); uint32_t one[4] = {0x2a, 0x15, 0x33, 0x0c}; ordinary(f, (uint8_t *)one, f.bytes);
                id<MTLCommandBuffer> c = [gQueue commandBuffer]; id<MTLComputeCommandEncoder> x = [c computeCommandEncoder]; [x setComputePipelineState:writer]; [x setTexture:v atIndex:0]; [x setBytes:one length:16 atIndex:0];
                [x dispatchThreads:MTLSizeMake(40, 24, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [x endEncoding]; [c commit]; [c waitUntilCompleted];
                for (unsigned y = 5; y < 29; ++y) for (unsigned px = 3; px < 43; ++px) memcpy(&want[(y * w + px) * f.bytes], one, f.bytes);
                check("compute"); Bytes p = pattern(f, 11, 3, 5); put(t, f, MTLRegionMake2D(1, 1, 11, 3), p);
                for (unsigned y = 0; y < 3; ++y) memcpy(&want[((y + 1) * w + 1) * f.bytes], &p[y * 11 * f.bytes], 11 * f.bytes);
                check("again");
            }
            {   // A clear, and a copy into a plain buffer.
                MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
                rp.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLCommandBuffer> c = [gQueue commandBuffer]; [[c renderCommandEncoderWithDescriptor:rp] endEncoding];
                id<MTLBuffer> b = [gDev newBufferWithLength:w * h * f.bytes options:MTLResourceStorageModeShared]; id<MTLBlitCommandEncoder> x = [c blitCommandEncoder];
                [x copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:w * f.bytes destinationBytesPerImage:w * h * f.bytes];
                [x endEncoding]; [c commit]; [c waitUntilCompleted]; memset(want.data(), 0, want.size()); if (memcmp(b.contents, want.data(), want.size())) bad += " clear:copy"; check("clear");
            }
            float colour[4]; const Bytes whole = texel(f, true, colour), mixed = texel(f, false, colour);
            for (int kept = 0; kept < 2 && !whole.empty(); ++kept) {    // Four samples that end in this texture; with kept the samples are stored as well.
                d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4; d.storageMode = MTLStorageModePrivate; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
                MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new]; r.vertexFunction = [gLib newFunctionWithName:@"corner"]; r.fragmentFunction = [gLib newFunctionWithName:@"two"]; r.rasterSampleCount = 4;
                r.colorAttachments[0].pixelFormat = f.format; id<MTLTexture> many = [gDev newTextureWithDescriptor:d]; id<MTLRenderPipelineState> p = [gDev newRenderPipelineStateWithDescriptor:r error:&e]; if (!many || !p) { bad += " no-samples"; break; }
                MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor new]; rp.colorAttachments[0].texture = many; rp.colorAttachments[0].resolveTexture = t; rp.colorAttachments[0].loadAction = MTLLoadActionClear;
                rp.colorAttachments[0].clearColor = MTLClearColorMake(colour[0], colour[1], colour[2], colour[3]); rp.colorAttachments[0].storeAction = kept ? MTLStoreActionStoreAndMultisampleResolve : MTLStoreActionMultisampleResolve;
                id<MTLCommandBuffer> c = [gQueue commandBuffer]; id<MTLRenderCommandEncoder> x = [c renderCommandEncoderWithDescriptor:rp]; [x setRenderPipelineState:p]; [x setScissorRect:MTLScissorRect{5, 7, 21, 40}];
                [x drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [x endEncoding]; [c commit]; [c waitUntilCompleted];
                for (unsigned y = 0; y < h; ++y) for (unsigned px = 0; px < w; ++px) memcpy(&want[(y * w + px) * f.bytes], (y >= 7 && y < 47 && px >= 5 && px < 26 ? mixed : whole).data(), f.bytes);
                check(kept ? "samples kept" : "samples");
            }
            ++cases; ++of[&mode - kModes][0]; if (!bad.empty()) { ++wrong; ++of[&mode - kModes][1]; printf("%s %s %ux%u:%s\n", mode.name, f.name, w, h, bad.c_str()); }
        }
        for (const auto &m : kModes) printf("%s: %u of %u wrong\n", m.name, of[&m - kModes][1], of[&m - kModes][0]);
        printf("storagetest on %s: %u of %u wrong\n", gDev.name.UTF8String, wrong, cases); return wrong != 0;
    }
}

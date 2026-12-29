// Does a shader see that a texture argument was left empty? is_null_texture() for each kind, bound and not, in a kernel and in a fragment function, from the function's
// own arguments and from an argument buffer; and what a shader makes of it that applies a table only when there is one.
// clang -fobjc-arc -framework Foundation -framework Metal nulltexture.m -o nulltexture; for the tablet add -arch arm64e -mmacosx-version-min=26.0
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct Out { uint bits; float value; };\n"
"kernel void look(texture2d<float> a [[texture(0)]], texture2d_array<float> b [[texture(1)]], texture3d<float> c [[texture(2)]], texturecube<float> d [[texture(3)]],\n"
"  depth2d<float> e [[texture(4)]], texture2d<float, access::write> f [[texture(5)]], texture2d<uint> g [[texture(6)]], texture2d_ms<float> h [[texture(7)]],\n"
"  device Out &o [[buffer(0)]]) {\n"
"  constexpr sampler s(filter::linear);\n"
"  o.bits = uint(is_null_texture(a)) | uint(is_null_texture(b)) << 1 | uint(is_null_texture(c)) << 2 | uint(is_null_texture(d)) << 3 | uint(is_null_texture(e)) << 4 |\n"
"    uint(is_null_texture(f)) << 5 | uint(is_null_texture(g)) << 6 | uint(is_null_texture(h)) << 7;\n"
"  float v = 1; if (!is_null_texture(c)) v *= c.sample(s, float3(.5)).r; o.value = v; }\n"
"struct Args { texture2d<float> a [[id(0)]]; texture3d<float> c [[id(1)]]; };\n"
"kernel void args(constant Args &x [[buffer(1)]], device Out &o [[buffer(0)]]) {\n"
"  constexpr sampler s(filter::linear); o.bits = uint(is_null_texture(x.a)) | uint(is_null_texture(x.c)) << 2;\n"
"  float v = 1; if (!is_null_texture(x.c)) v *= x.c.sample(s, float3(.5)).r; o.value = v; }\n"
"vertex float4 all(uint i [[vertex_id]]) { return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); }\n"
"fragment float4 shade(texture2d<float> a [[texture(0)]], texture3d<float> c [[texture(2)]]) {\n"
"  constexpr sampler s(filter::linear); float v = 1; if (!is_null_texture(c)) v *= c.sample(s, float3(.5)).r;\n"
"  return float4(is_null_texture(a), is_null_texture(c), v, 1); }\n";

typedef struct { uint32_t bits; float value; } Out;
static id<MTLDevice> gDevice;
static id<MTLCommandQueue> gQueue;
static int gWrong;

static id<MTLTexture> make(MTLTextureType type, MTLPixelFormat format, MTLTextureUsage usage)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = type, d.pixelFormat = format, d.width = d.height = 4, d.usage = usage;
    if (type == MTLTextureType3D) d.depth = 4;
    if (type == MTLTextureType2DArray) d.arrayLength = 2;
    if (type == MTLTextureType2DMultisample) d.sampleCount = 4;
    const BOOL lone = type == MTLTextureType2DMultisample || format == MTLPixelFormatDepth32Float;
    d.storageMode = lone ? MTLStorageModePrivate : MTLStorageModeShared;
    id<MTLTexture> t = [gDevice newTextureWithDescriptor:d];
    if (type == MTLTextureType3D) {                         // a quarter everywhere
        uint8_t half[4 * 4 * 4 * 4];
        memset(half, 64, sizeof half);
        [t replaceRegion:MTLRegionMake3D(0, 0, 0, 4, 4, 4) mipmapLevel:0 slice:0 withBytes:half bytesPerRow:16 bytesPerImage:64];
    }
    return t;
}
static void say(const char *what, uint32_t bits, uint32_t wanted, float value, float expected)
{
    const BOOL ok = bits == wanted && fabsf(value - expected) < 0.01f;
    gWrong += !ok;
    printf("%-46s empty %02x, value %.3f%s\n", what, bits, value, ok ? "" : [NSString stringWithFormat:@"   WRONG, should be %02x, %.3f", wanted, expected].UTF8String);
}

int main(void)
{
    @autoreleasepool {
        gDevice = MTLCreateSystemDefaultDevice();
        gQueue = [gDevice newCommandQueue];
        printf("%s\n", gDevice.name.UTF8String);
        NSError *error = nil;
        id<MTLLibrary> library = [gDevice newLibraryWithSource:kSource options:nil error:&error];
        if (!library) { printf("no library: %s\n", error.localizedDescription.UTF8String); return 2; }
        const MTLTextureUsage read = MTLTextureUsageShaderRead;
        NSArray<id<MTLTexture>> *t = @[
            make(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, read), make(MTLTextureType2DArray, MTLPixelFormatRGBA8Unorm, read), make(MTLTextureType3D, MTLPixelFormatRGBA8Unorm, read),
            make(MTLTextureTypeCube, MTLPixelFormatRGBA8Unorm, read), make(MTLTextureType2D, MTLPixelFormatDepth32Float, read | MTLTextureUsageRenderTarget),
            make(MTLTextureType2D, MTLPixelFormatRGBA8Unorm, MTLTextureUsageShaderWrite), make(MTLTextureType2D, MTLPixelFormatRGBA8Uint, read),
            make(MTLTextureType2DMultisample, MTLPixelFormatRGBA8Unorm, read | MTLTextureUsageRenderTarget)];
        const float quarter = 64 / 255.f;

        id<MTLComputePipelineState> look = [gDevice newComputePipelineStateWithFunction:[library newFunctionWithName:@"look"] error:&error];
        id<MTLComputePipelineState> args = [gDevice newComputePipelineStateWithFunction:[library newFunctionWithName:@"args"] error:&error];
        if (!look || !args) { printf("no pipeline: %s\n", error.localizedDescription.UTF8String); return 2; }
        const uint32_t sets[] = {0, 0xff, 0x01, 0x04, 0x55, 0xaa, 0xfb};    // which are left empty
        for (unsigned n = 0; n < sizeof sets / sizeof *sets; ++n) {
            id<MTLBuffer> out = [gDevice newBufferWithLength:sizeof(Out) options:MTLResourceStorageModeShared];
            id<MTLCommandBuffer> b = [gQueue commandBuffer];
            id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
            [e setComputePipelineState:look];
            for (unsigned i = 0; i < 8; ++i) if (!(sets[n] >> i & 1)) [e setTexture:t[i] atIndex:i];
            [e setBuffer:out offset:0 atIndex:0];
            [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            [e endEncoding], [b commit], [b waitUntilCompleted];
            const Out *o = out.contents;
            say([NSString stringWithFormat:@"kernel, left empty %02x", sets[n]].UTF8String, b.error ? 0xdead : o->bits, sets[n], o->value, sets[n] & 4 ? 1 : quarter);
        }
        for (uint32_t empty = 0; empty < 8; ++empty) {
            if (empty & 2) continue;
            id<MTLArgumentEncoder> a = [[library newFunctionWithName:@"args"] newArgumentEncoderWithBufferIndex:1];
            id<MTLBuffer> table = [gDevice newBufferWithLength:a.encodedLength options:MTLResourceStorageModeShared], out = [gDevice newBufferWithLength:sizeof(Out) options:0];
            [a setArgumentBuffer:table offset:0];
            [a setTexture:empty & 1 ? nil : t[0] atIndex:0], [a setTexture:empty & 4 ? nil : t[2] atIndex:1];
            id<MTLCommandBuffer> b = [gQueue commandBuffer];
            id<MTLComputeCommandEncoder> e = [b computeCommandEncoder];
            [e setComputePipelineState:args];
            [e useResource:t[0] usage:MTLResourceUsageRead], [e useResource:t[2] usage:MTLResourceUsageRead];
            [e setBuffer:out offset:0 atIndex:0], [e setBuffer:table offset:0 atIndex:1];
            [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            [e endEncoding], [b commit], [b waitUntilCompleted];
            const Out *o = out.contents;
            say([NSString stringWithFormat:@"argument buffer, left empty %02x", empty].UTF8String, b.error ? 0xdead : o->bits, empty, o->value, empty & 4 ? 1 : quarter);
        }
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [library newFunctionWithName:@"all"], d.fragmentFunction = [library newFunctionWithName:@"shade"];
        d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
        id<MTLRenderPipelineState> shade = [gDevice newRenderPipelineStateWithDescriptor:d error:&error];
        if (!shade) { printf("no pipeline: %s\n", error.localizedDescription.UTF8String); return 2; }
        for (uint32_t empty = 0; empty < 8; ++empty) {
            if (empty & 2) continue;
            id<MTLTexture> target = make(MTLTextureType2D, MTLPixelFormatRGBA32Float, MTLTextureUsageRenderTarget);
            MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
            p.colorAttachments[0].texture = target, p.colorAttachments[0].loadAction = MTLLoadActionClear, p.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLCommandBuffer> b = [gQueue commandBuffer];
            id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:p];
            [e setRenderPipelineState:shade];
            if (!(empty & 1)) [e setFragmentTexture:t[0] atIndex:0];
            if (!(empty & 4)) [e setFragmentTexture:t[2] atIndex:2];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [e endEncoding], [b commit], [b waitUntilCompleted];
            float pixel[4 * 4 * 4];
            [target getBytes:pixel bytesPerRow:64 fromRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0];
            const float *q = pixel + 4 * 5;
            say([NSString stringWithFormat:@"fragment, left empty %02x", empty].UTF8String, b.error ? 0xdead : (uint32_t)(q[0] > .5f) | (uint32_t)(q[1] > .5f) << 2, empty, q[2],
                empty & 4 ? 1 : quarter);
        }
        printf("nulltexture: %d wrong\n", gWrong);
    }
    return gWrong != 0;
}

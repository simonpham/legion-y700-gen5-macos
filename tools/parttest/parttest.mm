// tools/parttest [NAMEPART]: is a parallel render pass (MTLParallelRenderCommandEncoder) what its parts say? Several threads record parts of one pass; the
// result has to be that of the same parts as passes of their own, one after the other: every encoder starts with its defaults, and the order is the one in
// which the encoders were made, not the one in which the threads were done. Games made with Unity or Unreal draw like this.
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#include <functional>
#include <string>
#include <vector>

typedef id<MTLRenderCommandEncoder> Enc;
static const NSUInteger kSide = 128;
static id<MTLDevice> gDevice;
static id<MTLCommandQueue> gQueue;
static id<MTLLibrary> gLibrary;

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "struct Box { float4 place; float4 color; float depth; float pad[3]; };\n"
    "struct Out { float4 p [[position]]; float4 c; float2 t; };\n"
    "vertex Out boxv(uint i [[vertex_id]], uint n [[instance_id]], constant Box *b [[buffer(0)]]) {\n"
    "  float2 c = float2(i & 1, i >> 1); constant Box &q = b[n]; Out o; o.p = float4(q.place.xy + c * q.place.zw, q.depth, 1); o.c = q.color; o.t = c; return o; }\n"
    "struct In { float2 p [[attribute(0)]]; float4 c [[attribute(1)]]; };\n"
    "vertex Out attrv(In in [[stage_in]], uint n [[instance_id]]) { Out o; o.p = float4(in.p + float2(n) * .2, .5, 1); o.c = in.c; o.t = in.p; return o; }\n"
    "fragment float4 plainf(Out in [[stage_in]]) { return in.c; }\n"
    "fragment float4 grainf(Out in [[stage_in]], texture2d<float> g [[texture(0)]], sampler s [[sampler(0)]]) { return in.c * g.sample(s, in.t * 3); }\n"
    "struct Three { float4 a [[color(0)]]; float4 b [[color(1)]]; float4 c [[color(2)]]; };\n"
    "fragment Three threef(Out in [[stage_in]]) { Three o; o.a = in.c; o.b = in.c.bgra; o.c = float4(in.t, in.c.r, 1); return o; }\n"
    "fragment float4 constf(Out in [[stage_in]], constant float4 &tint [[buffer(1)]]) { return in.c * tint; }\n"
    "fragment float4 countf(Out in [[stage_in]], device atomic_uint *n [[buffer(1)]], constant uint &at [[buffer(2)]]) {\n"
    "  atomic_fetch_add_explicit(n + at, 1, memory_order_relaxed); return in.c; }\n"
    "struct Table { constant float4 *tint; };\n"
    "fragment float4 tablef(Out in [[stage_in]], constant Table &t [[buffer(1)]]) { return in.c * t.tint[0]; }\n"
    "fragment float4 fetchf(Out in [[stage_in]], float4 old [[color(0)]]) { return float4(old.gbr * .5 + in.c.rgb * .5, 1); }\n"
    "kernel void tints(device float4 *o [[buffer(0)]], constant float4 &v [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = v * (1 + float(i % 3)) / 3; }\n";

struct Box { float place[4], color[4], depth, pad[3]; };
static Box box(unsigned seed, float depth = .5f, float alpha = 1) {
    const float x = float((seed * 37) % 101) / 101 * 1.4f - 1, y = float((seed * 53) % 97) / 97 * 1.4f - 1;
    return {{x, y, .25f + float(seed % 5) * .12f, .25f + float(seed % 7) * .08f}, {float(seed % 4) / 3, float((seed / 3) % 5) / 4, float((seed / 7) % 3) / 2, alpha}, depth, {}};
}

struct Want {
    std::vector<MTLPixelFormat> colors{MTLPixelFormatRGBA8Unorm};
    bool depth = false, surface = false, late = false;
    NSUInteger samples = 1;
};
static id<MTLRenderPipelineState> state(const Want &w, NSString *v, NSString *f, bool blend = false, MTLVertexDescriptor *vd = nil) {
    static NSMutableDictionary *kept = [NSMutableDictionary new];
    NSString *key = [NSString stringWithFormat:@"%@ %@ %d %d %lu %zu %lu", v, f, blend, w.depth, w.samples, w.colors.size(), (unsigned long)w.colors[0]];
    if (kept[key]) return kept[key];
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [gLibrary newFunctionWithName:v];
    d.fragmentFunction = [gLibrary newFunctionWithName:f];
    d.vertexDescriptor = vd;
    d.rasterSampleCount = w.samples;
    for (size_t i = 0; i < w.colors.size(); ++i) d.colorAttachments[i].pixelFormat = w.colors[i];
    if (w.depth) d.depthAttachmentPixelFormat = d.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
    if (blend) {
        d.colorAttachments[0].blendingEnabled = YES;
        d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorBlendColor;
        d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    }
    NSError *e = nil;
    id<MTLRenderPipelineState> s = [gDevice newRenderPipelineStateWithDescriptor:d error:&e];
    if (!s) { printf("no pipeline %s: %s\n", key.UTF8String, e.localizedDescription.UTF8String); exit(2); }
    return kept[key] = s;
}
static id<MTLDepthStencilState> depthState(MTLCompareFunction f, bool write, MTLCompareFunction sf = MTLCompareFunctionAlways, MTLStencilOperation pass = MTLStencilOperationKeep) {
    MTLDepthStencilDescriptor *d = [MTLDepthStencilDescriptor new];
    d.depthCompareFunction = f;
    d.depthWriteEnabled = write;
    d.frontFaceStencil.stencilCompareFunction = d.backFaceStencil.stencilCompareFunction = sf;
    d.frontFaceStencil.depthStencilPassOperation = d.backFaceStencil.depthStencilPassOperation = pass;
    return [gDevice newDepthStencilStateWithDescriptor:d];
}
static void quad(Enc e, const Box &b, unsigned instances = 1) {
    [e setVertexBytes:&b length:sizeof b atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:instances];
}

struct Scene {
    std::string name;
    unsigned parts;
    Want want;
    std::function<void(Enc, unsigned)> draw;                      // what one part records
    std::function<void(id<MTLCommandBuffer>)> before, after;      // in the same command buffer
    std::function<void()> prepare, late;                          // before anything is recorded; after recording, before the commit
    std::function<std::vector<uint8_t>()> extra;                  // what else has to be the same
    bool counts = false;                                          // counts visible pixels
};
enum Way { kApart, kTogether };

static std::vector<uint8_t> run(const Scene &s, Way way, std::string &error) {
    std::vector<id<MTLTexture>> into, many;
    std::vector<uint8_t> got;
    if (s.prepare) s.prepare();
    for (MTLPixelFormat f : s.want.colors) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:kSide height:kSide mipmapped:NO];
        d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        d.storageMode = MTLStorageModeShared;
        if (s.want.surface) {
            IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(kSide), (id)kIOSurfaceHeight: @(kSide),
                (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @(uint32_t('RGBA'))});
            into.push_back([gDevice newTextureWithDescriptor:d iosurface:surf plane:0]);
            CFRelease(surf);
        } else into.push_back([gDevice newTextureWithDescriptor:d]);
        if (s.want.samples > 1) {
            d.textureType = MTLTextureType2DMultisample;
            d.sampleCount = s.want.samples;
            d.storageMode = MTLStorageModePrivate;
            many.push_back([gDevice newTextureWithDescriptor:d]);
        }
    }
    id<MTLTexture> depth = nil;
    if (s.want.depth) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float_Stencil8 width:kSide height:kSide mipmapped:NO];
        if (s.want.samples > 1) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = s.want.samples; }
        d.usage = MTLTextureUsageRenderTarget;
        d.storageMode = MTLStorageModePrivate;
        depth = [gDevice newTextureWithDescriptor:d];
    }
    id<MTLBuffer> seen = s.counts ? [gDevice newBufferWithLength:4096 options:MTLResourceStorageModeShared] : nil;
    auto pass = [&](bool first, bool only) {
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        for (size_t i = 0; i < into.size(); ++i) {
            auto *a = p.colorAttachments[i];
            a.texture = many.empty() ? into[i] : many[i];
            a.loadAction = first ? MTLLoadActionClear : MTLLoadActionLoad;
            a.clearColor = MTLClearColorMake(.1, .2 * (i + 1), .3, 1);
            a.storeAction = MTLStoreActionStore;
            if (!many.empty()) { a.resolveTexture = into[i]; a.storeAction = only ? MTLStoreActionMultisampleResolve : MTLStoreActionStoreAndMultisampleResolve; }
            if (only && s.want.late) a.storeAction = MTLStoreActionUnknown;
        }
        if (depth) {
            p.depthAttachment.texture = p.stencilAttachment.texture = depth;
            p.depthAttachment.loadAction = p.stencilAttachment.loadAction = first ? MTLLoadActionClear : MTLLoadActionLoad;
            p.depthAttachment.storeAction = p.stencilAttachment.storeAction = only ? MTLStoreActionDontCare : MTLStoreActionStore;
            p.depthAttachment.clearDepth = 1;
        }
        p.visibilityResultBuffer = seen;
        return p;
    };
    id<MTLCommandBuffer> cb = [gQueue commandBuffer];
    if (s.before) s.before(cb);
    if (way == kApart) {
        for (unsigned k = 0; k < std::max(s.parts, 1u); ++k) {
            Enc e = [cb renderCommandEncoderWithDescriptor:pass(k == 0, false)];
            if (k < s.parts) s.draw(e, k);
            [e endEncoding];
        }
    } else {
        id<MTLParallelRenderCommandEncoder> all = [cb parallelRenderCommandEncoderWithDescriptor:pass(true, true)];
        std::vector<Enc> part;
        for (unsigned k = 0; k < s.parts; ++k) part.push_back([all renderCommandEncoder]);
        const Enc *p = part.data();
        const Scene *scene = &s;
        dispatch_apply(s.parts, DISPATCH_APPLY_AUTO, ^(size_t k) {
            const unsigned mine = scene->parts - 1 - (unsigned)k;             // the last part is the first to be done
            scene->draw(p[mine], mine);
            [p[mine] endEncoding];
        });
        if (s.want.late) for (size_t i = 0; i < into.size(); ++i) [all setColorStoreAction:MTLStoreActionStore atIndex:i];
        [all endEncoding];
    }
    if (s.after) s.after(cb);
    if (s.late) s.late();
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.error) error = cb.error.localizedDescription.UTF8String;
    for (id<MTLTexture> t : into) {
        const NSUInteger row = kSide * (t.pixelFormat == MTLPixelFormatRGBA16Float ? 8 : 4), at = got.size();
        got.resize(at + row * kSide);
        [t getBytes:got.data() + at bytesPerRow:row fromRegion:MTLRegionMake2D(0, 0, kSide, kSide) mipmapLevel:0];
    }
    if (s.extra) { const auto more = s.extra(); got.insert(got.end(), more.begin(), more.end()); }
    if (seen) got.insert(got.end(), (uint8_t *)seen.contents, (uint8_t *)seen.contents + 8 * s.parts);
    return got;
}

static std::vector<Scene> scenes() {
    std::vector<Scene> all;
    const Want one;
    id<MTLSamplerState> repeat = [gDevice newSamplerStateWithDescriptor:({ MTLSamplerDescriptor *d = [MTLSamplerDescriptor new]; d.sAddressMode = d.tAddressMode = MTLSamplerAddressModeRepeat; d; })];
    MTLTextureDescriptor *gd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:8 mipmapped:NO];
    gd.storageMode = MTLStorageModeShared;
    id<MTLTexture> grain = [gDevice newTextureWithDescriptor:gd];
    uint32_t dots[64];
    for (int i = 0; i < 64; ++i) dots[i] = 0xff000000u | uint32_t(i * 0x3a7f1d) % 0xffffffu;
    [grain replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:dots bytesPerRow:32];

    for (unsigned parts : {1u, 4u, 24u}) all.push_back({"order of " + std::to_string(parts) + " parts", parts, one, [=](Enc e, unsigned k) {
        for (unsigned i = 0; i < 40; ++i) {
            [e setRenderPipelineState:state(one, @"boxv", i & 1 ? @"grainf" : @"plainf")];
            [e setFragmentTexture:grain atIndex:0];
            [e setFragmentSamplerState:repeat atIndex:0];
            quad(e, box(k * 40 + i));
        }
    }});
    all.push_back({"nothing at all", 0, one, [](Enc, unsigned) {}});
    all.push_back({"parts that draw nothing", 5, one, [=](Enc e, unsigned k) {
        if (k == 0) return;                                                    // one is empty, the even ones only set
        [e setRenderPipelineState:state(one, @"boxv", @"plainf")];
        [e setScissorRect:MTLScissorRect{0, 0, 90, 90}];
        if (k & 1) quad(e, box(k));
    }});
    Want deep = one;
    deep.depth = true;
    all.push_back({"every part starts with the defaults", 8, deep, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(deep, @"boxv", @"plainf", true)];
        if (k & 1) {                                                          // sets all there is; the next part sets nothing
            [e setViewport:MTLViewport{10, 10, 60, 60, .2, .9}];
            [e setScissorRect:MTLScissorRect{20, 20, 30, 30}];
            [e setCullMode:MTLCullModeFront];
            [e setFrontFacingWinding:MTLWindingCounterClockwise];
            [e setTriangleFillMode:MTLTriangleFillModeLines];
            [e setBlendColorRed:.9 green:.7 blue:.5 alpha:1];
            [e setDepthBias:4 slopeScale:2 clamp:1];
            [e setDepthClipMode:MTLDepthClipModeClamp];
            [e setDepthStencilState:depthState(MTLCompareFunctionLess, true, MTLCompareFunctionNotEqual, MTLStencilOperationReplace)];
            [e setStencilReferenceValue:k];
        } else if (k & 2) [e setBlendColorRed:.3 green:1 blue:.8 alpha:1];
        for (unsigned i = 0; i < 6; ++i) quad(e, box(k * 6 + i, .2f + .1f * i, .5f));
    }});
    all.push_back({"depth and stencil across parts", 6, deep, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(deep, @"boxv", @"plainf")];
        [e setDepthStencilState:k < 3 ? depthState(MTLCompareFunctionLess, true, MTLCompareFunctionAlways, MTLStencilOperationIncrementClamp)
                                      : depthState(MTLCompareFunctionAlways, false, MTLCompareFunctionEqual)];
        [e setStencilReferenceValue:k - 1];
        for (unsigned i = 0; i < 10; ++i) quad(e, box(k * 10 + i, .9f - float((k * 10 + i) * 7 % 40) / 50));
    }});
    Want smooth = deep;
    smooth.samples = 4;
    all.push_back({"four samples, resolved", 5, smooth, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(smooth, @"boxv", @"plainf")];
        [e setDepthStencilState:depthState(MTLCompareFunctionLess, true)];
        for (unsigned i = 0; i < 10; ++i) quad(e, box(k * 10 + i, .9f - float((k * 10 + i) * 11 % 40) / 50));
    }});
    Want three;
    three.colors = {MTLPixelFormatRGBA8Unorm, MTLPixelFormatBGRA8Unorm, MTLPixelFormatRGBA16Float};
    all.push_back({"three pictures at once", 4, three, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(three, @"boxv", @"threef")];
        for (unsigned i = 0; i < 8; ++i) quad(e, box(k * 8 + i));
    }});
    struct Corner { float p[2], c[4]; };
    std::vector<Corner> corners;
    std::vector<uint32_t> wide;
    for (unsigned i = 0; i < 64; ++i) {
        const Box b = box(i);
        for (int c = 0; c < 4; ++c) corners.push_back({{b.place[0] + (c & 1) * b.place[2] * .6f, b.place[1] + (c >> 1) * b.place[3] * .6f}, {b.color[0], b.color[1], b.color[2], 1}});
        for (int c : {0, 1, 2, 2, 1, 3}) wide.push_back(i * 4 + c);
    }
    std::vector<uint16_t> narrow(wide.begin(), wide.end());
    id<MTLBuffer> cb = [gDevice newBufferWithBytes:corners.data() length:corners.size() * sizeof(Corner) options:0];
    id<MTLBuffer> wb = [gDevice newBufferWithBytes:wide.data() length:wide.size() * 4 options:0];
    id<MTLBuffer> nb = [gDevice newBufferWithBytes:narrow.data() length:narrow.size() * 2 options:0];
    MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
    vd.attributes[0].format = MTLVertexFormatFloat2;
    vd.attributes[1].format = MTLVertexFormatFloat4;
    vd.attributes[1].offset = 8;
    vd.attributes[0].bufferIndex = vd.attributes[1].bufferIndex = 3;
    vd.layouts[3].stride = sizeof(Corner);
    const MTLDrawIndexedPrimitivesIndirectArguments told = {18, 2, 12, 8, 0};
    id<MTLBuffer> indirect = [gDevice newBufferWithBytes:&told length:sizeof told options:0];
    all.push_back({"indices, attributes, indirect draws", 6, one, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(one, @"attrv", @"plainf", false, vd)];
        [e setVertexBuffer:cb offset:(k & 1) * 16 * sizeof(Corner) atIndex:3];
        for (unsigned i = 0; i < 6; ++i) {
            if (k == 4) [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:MTLIndexTypeUInt32 indexBuffer:wb indexBufferOffset:0 indirectBuffer:indirect indirectBufferOffset:0];
            else if (i & 1) [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:MTLIndexTypeUInt16 indexBuffer:nb indexBufferOffset:(k * 6 + i) * 12];
            else [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:MTLIndexTypeUInt32 indexBuffer:wb indexBufferOffset:k * 24 instanceCount:3 baseVertex:i * 4 baseInstance:0];
        }
    }});

    // Constants at places that are no multiple of 16, written by whoever came before. The buffer starts out black.
    id<MTLBuffer> tint = [gDevice newBufferWithLength:4096 options:MTLResourceStorageModeShared], ink = [gDevice newBufferWithLength:4096 options:MTLResourceStorageModeShared];
    for (int i = 0; i < 1024; ++i) ((float *)ink.contents)[i] = float(i * 7 % 11) / 10;
    auto black = [=] { memset(tint.contents, 0, 4096); };
    auto useTint = [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(one, @"boxv", @"constf")];
        for (unsigned i = 0; i < 6; ++i) {
            [e setFragmentBuffer:tint offset:4 + (k * 6 + i) * 20 atIndex:1];
            quad(e, box(k * 6 + i));
        }
    };
    all.push_back({"constants copied just before", 4, one, useTint, [=](id<MTLCommandBuffer> c) {
        id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
        [b copyFromBuffer:ink sourceOffset:0 toBuffer:tint destinationOffset:0 size:2048];
        [b endEncoding];
    }, nullptr, black});
    id<MTLComputePipelineState> tints = [gDevice newComputePipelineStateWithFunction:[gLibrary newFunctionWithName:@"tints"] error:nil];
    auto compute = [=](id<MTLCommandBuffer> c, float v) {
        const float value[4] = {v, 1 - v, v * v, 1};
        id<MTLComputeCommandEncoder> e = [c computeCommandEncoder];
        [e setComputePipelineState:tints];
        [e setBuffer:tint offset:0 atIndex:0];
        [e setBytes:value length:16 atIndex:1];
        [e dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [e endEncoding];
    };
    all.push_back({"constants calculated just before", 4, one, useTint, [=](id<MTLCommandBuffer> c) { compute(c, .8f); }, nullptr, black});
    all.push_back({"constants from the buffer before", 4, one, useTint, nullptr, nullptr, [=] {
        black();
        id<MTLCommandBuffer> c = [gQueue commandBuffer];
        compute(c, .6f);
        [c commit];
    }});
    all.push_back({"constants written after recording", 4, one, useTint, nullptr, nullptr, black, [=] { memcpy(tint.contents, ink.contents, 2048); }});

    id<MTLBuffer> count = [gDevice newBufferWithLength:256 options:MTLResourceStorageModeShared], copy = [gDevice newBufferWithLength:256 options:MTLResourceStorageModeShared];
    all.push_back({"fragments that write", 6, one, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(one, @"boxv", @"countf")];
        [e setFragmentBuffer:count offset:0 atIndex:1];
        [e setFragmentBytes:&k length:4 atIndex:2];
        for (unsigned i = 0; i < 3; ++i) quad(e, box(k * 3 + i));
    }, nullptr, [=](id<MTLCommandBuffer> c) {
        id<MTLBlitCommandEncoder> b = [c blitCommandEncoder];
        [b copyFromBuffer:count sourceOffset:0 toBuffer:copy destinationOffset:0 size:256];
        [b endEncoding];
    }, [=] { memset(count.contents, 0, 256); memset(copy.contents, 0, 256); }, nullptr, [=] {
        return std::vector<uint8_t>((uint8_t *)copy.contents, (uint8_t *)copy.contents + 256);
    }});
    std::vector<id<MTLBuffer>> tables, values;
    for (int i = 0; i < 5; ++i) {
        const float v[4] = {i / 4.f, 1 - i / 5.f, .6f, 1};
        values.push_back([gDevice newBufferWithBytes:v length:16 options:0]);
        const uint64_t where = values[i].gpuAddress;
        tables.push_back([gDevice newBufferWithBytes:&where length:8 options:0]);
    }
    all.push_back({"tables with addresses", 5, one, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(one, @"boxv", @"tablef")];
        [e useResource:values[k] usage:MTLResourceUsageRead stages:MTLRenderStageFragment];
        [e setFragmentBuffer:tables[k] offset:0 atIndex:1];
        for (unsigned i = 0; i < 4; ++i) quad(e, box(k * 4 + i));
    }});
    all.push_back({"the color that is there", 6, one, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(one, @"boxv", k % 3 ? @"fetchf" : @"plainf")];
        for (unsigned i = 0; i < 4; ++i) quad(e, box(k * 4 + i));
    }});
    Want shown = one;
    shown.surface = true;
    all.push_back({"into a surface", 4, shown, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(shown, @"boxv", @"plainf")];
        for (unsigned i = 0; i < 8; ++i) quad(e, box(k * 8 + i));
    }});
    Want late = one;
    late.late = true;
    all.push_back({"told to store at the end", 3, late, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(late, @"boxv", @"plainf")];
        for (unsigned i = 0; i < 8; ++i) quad(e, box(k * 8 + i));
    }});
    Scene seen{"counting what is visible", 4, deep, [=](Enc e, unsigned k) {
        [e setRenderPipelineState:state(deep, @"boxv", @"plainf")];
        [e setDepthStencilState:depthState(MTLCompareFunctionLess, true)];
        [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:k * 8];
        for (unsigned i = 0; i < 5; ++i) quad(e, box(k * 5 + i, .9f - float((k * 5 + i) * 7 % 20) / 25));
    }};
    seen.counts = true;
    all.push_back(seen);
    return all;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        for (id<MTLDevice> d in MTLCopyAllDevices()) if (!gDevice || [d.name isEqualToString:@"Apple M3"]) gDevice = d;
        gQueue = [gDevice newCommandQueue];
        NSError *e = nil;
        gLibrary = [gDevice newLibraryWithSource:kSource options:nil error:&e];
        if (!gLibrary) { printf("no library: %s\n", e.localizedDescription.UTF8String); return 2; }
        int wrong = 0, done = 0;
        for (const Scene &s : scenes()) @autoreleasepool {
            if (argc > 1 && s.name.find(argv[1]) == std::string::npos) continue;
            std::string e1, e2;
            const auto want = run(s, kApart, e1), got = run(s, kTogether, e2);
            size_t off = 0;
            for (size_t i = 0; i < want.size(); ++i) off += want[i] != got[i];
            bool flat = s.parts > 0;                                         // a picture with nothing in it proves nothing
            for (size_t i = 4; flat && i < kSide * kSide * 4; ++i) flat = want[i] == want[i & 3];
            const bool ok = off == 0 && e1.empty() && e2.empty() && !flat;
            printf("%-38s %s", s.name.c_str(), ok ? "right\n" : "WRONG:");
            if (!ok) printf(" %zu of %zu bytes differ%s%s%s%s\n", off, want.size(), flat ? ", the picture is empty" : "", e1.empty() ? "" : ", apart: ", e1.c_str(), e2.empty() ? "" : (", together: " + e2).c_str());
            fflush(stdout);
            wrong += !ok;
            ++done;
        }
        printf("parttest on %s: %d of %d wrong\n", gDevice.name.UTF8String, wrong, done);
        return wrong ? 1 : 0;
    }
}

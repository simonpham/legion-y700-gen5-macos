// tools/texlists: a list of textures or samplers (array<texture2d<float>, 6>), one picked by a number: the same for all threads, one of each thread's own, or fixed.
// Read, sampled, gathered, asked for its size and written, at levels too, for every shape, and drawn. Each texel holds the number of its texture, level, layer or face and
// place, so the right answer is known without another machine.
//   texlists [PART]     a line for each wrong case, then how many
// clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -o texlists texlists.mm && codesign -s - -f texlists
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <functional>
#include <string>
#include <vector>
static const uint32_t kMany = 6, kSide = 8, kLevels = 3, kThreads = 4096;
struct Ask { uint32_t which, level, layer, x, y; };
static float texel(uint32_t t, uint32_t l, uint32_t s, uint32_t x, uint32_t y) { return float(1 + t * 8192 + l * 2048 + s * 128 + y * 8 + x); }
int main(int argc, char **argv)
{
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; const char *part = argc > 1 ? argv[1] : ""; int all = 0, bad = 0;
        const auto make = [&](MTLTextureType type, uint32_t slices, uint32_t depth, MTLPixelFormat format, bool filled) {
            NSMutableArray *list = [NSMutableArray array];
            for (uint32_t t = 0; t < kMany; ++t) {
                MTLTextureDescriptor *d = [MTLTextureDescriptor new]; d.textureType = type; d.pixelFormat = format; d.width = d.height = kSide; d.depth = depth; d.mipmapLevelCount = kLevels; d.storageMode = MTLStorageModeShared;
                if (type == MTLTextureType2DArray) d.arrayLength = slices; d.usage = MTLTextureUsageShaderRead | (filled ? 0 : MTLTextureUsageShaderWrite); id<MTLTexture> x = [dev newTextureWithDescriptor:d];
                for (uint32_t l = 0; l < kLevels; ++l) for (uint32_t s = 0; s < slices; ++s) {
                    const uint32_t w = kSide >> l, deep = std::max(1u, depth >> l); std::vector<float> p(w * w * deep);
                    for (uint32_t z = 0; z < deep; ++z) for (uint32_t k = 0; k < w * w; ++k) p[z * w * w + k] = filled ? texel(t, l, s + z, k % w, k / w) : 0;
                    [x replaceRegion:MTLRegionMake3D(0, 0, 0, w, w, deep) mipmapLevel:l slice:s withBytes:p.data() bytesPerRow:w * 4 bytesPerImage:w * w * 4];
                }
                [list addObject:x];
            }
            return list;
        };
        // What the program does with m[w]: a.x the level, a.y the layer or face, a.zw the place. The answer in floats.
        struct Case { const char *name, *type, *body; int shape; bool writes; std::function<float(const Ask &)> want; };
        const auto here = [](const Ask &a) { return texel(a.which, a.level, a.layer, a.x, a.y); }; const auto top = [](const Ask &a) { return texel(a.which, 0, a.layer, a.x, a.y); };
        const std::vector<Case> cases = {
            {"read", "texture2d<float>", "r = m[w].read(a.zw).x;", 0, 0, [](const Ask &a) { return texel(a.which, 0, 0, a.x, a.y); }},
            {"read a level", "texture2d<float>", "r = m[w].read(a.zw, a.x).x;", 0, 0, [](const Ask &a) { return texel(a.which, a.level, 0, a.x, a.y); }},
            {"read level 1", "texture2d<float>", "r = m[w].read(a.zw >> uint(a.x == 0), 1).x;", 0, 0, [](const Ask &a) { return texel(a.which, 1, 0, a.level ? a.x : a.x >> 1, a.level ? a.y : a.y >> 1); }},
            {"sample", "texture2d<float>", "r = m[w].sample(s, (float2(a.zw) + 0.5f) / float(8 >> a.x), level(a.x)).x;", 0, 0, [](const Ask &a) { return texel(a.which, a.level, 0, a.x, a.y); }},
            {"gather", "texture2d<float>", "r = m[w].gather(s, (float2(a.zw) + 1.0f) / 8.0f).w;", 0, 0, [](const Ask &a) { return texel(a.which, 0, 0, a.x, a.y); }},
            {"size", "texture2d<float>", "r = float(m[w].get_width(a.x) * 100 + m[w].get_num_mip_levels());", 0, 0, [](const Ask &a) { return float((kSide >> a.level) * 100 + kLevels); }},
            {"layers, read", "texture2d_array<float>", "r = m[w].read(a.zw, a.y, a.x).x;", 1, 0, here}, {"layers, sample", "texture2d_array<float>", "r = m[w].sample(s, (float2(a.zw) + 0.5f) / float(8 >> a.x), a.y, level(a.x)).x;", 1, 0, here},
            {"cube, read", "texturecube<float>", "r = m[w].read(a.zw, a.y).x;", 2, 0, top}, {"cube, read a level", "texturecube<float>", "r = m[w].read(a.zw, a.y, a.x).x;", 2, 0, here},
            {"cube, sample", "texturecube<float>", "float2 u = (float2(a.zw) + 0.5f) / float(8 >> a.x) * 2 - 1; float3 d[6] = {{1, -u.y, -u.x}, {-1, -u.y, u.x}, {u.x, 1, u.y}, {u.x, -1, -u.y}, {u.x, -u.y, 1}, {-u.x, -u.y, -1}}; r = m[w].sample(s, d[a.y], level(a.x)).x;", 2, 0, here},
            {"3D, read", "texture3d<float>", "r = m[w].read(uint3(a.zw, a.y & ((8u >> a.x) - 1)), a.x).x;", 3, 0, [](const Ask &a) { return texel(a.which, a.level, a.layer & ((8u >> a.level) - 1), a.x, a.y); }},
            {"3D, sample", "texture3d<float>", "r = m[w].sample(s, (float3(uint3(a.zw, a.y & ((8u >> a.x) - 1))) + 0.5f) / float(8 >> a.x), level(a.x)).x;", 3, 0, [](const Ask &a) { return texel(a.which, a.level, a.layer & ((8u >> a.level) - 1), a.x, a.y); }},
            {"write", "texture2d<float, access::write>", "m[w].write(float4(v), a.zw);", 4, 1, top}, {"write a level", "texture2d<float, access::write>", "m[w].write(float4(v), a.zw, a.x);", 4, 1, here},
            {"write level 2", "texture2d<float, access::write>", "if (a.x == 2) m[w].write(float4(v), a.zw, 2);", 4, 1, here}, {"cube, write a level", "texturecube<float, access::write>", "m[w].write(float4(v), a.zw, a.y, a.x);", 5, 1, here},
        };
        NSArray *shapes[] = {make(MTLTextureType2D, 1, 1, MTLPixelFormatR32Float, true), make(MTLTextureType2DArray, 6, 1, MTLPixelFormatR32Float, true), make(MTLTextureTypeCube, 6, 1, MTLPixelFormatR32Float, true), make(MTLTextureType3D, 1, 8, MTLPixelFormatR32Float, true)};
        std::vector<Ask> asks(kThreads); std::vector<uint32_t> packed(kThreads * 4);
        for (uint32_t i = 0; i < kThreads; ++i) { uint32_t h = i * 2654435761u; Ask &a = asks[i]; a.level = (h >> 8) % kLevels; a.layer = (h >> 12) % 6; a.x = (h >> 16) % (kSide >> a.level); a.y = (h >> 20) % (kSide >> a.level); a.which = (h >> 24) % kMany;
            packed[i * 4] = a.level; packed[i * 4 + 1] = a.layer; packed[i * 4 + 2] = a.x; packed[i * 4 + 3] = a.y; }
        id<MTLBuffer> in = [dev newBufferWithBytes:packed.data() length:kThreads * 16 options:0], own = [dev newBufferWithLength:kThreads * 4 options:0], out = [dev newBufferWithLength:kThreads * 4 options:0], value = [dev newBufferWithLength:kThreads * 4 options:0];
        for (uint32_t i = 0; i < kThreads; ++i) ((uint32_t *)own.contents)[i] = asks[i].which;
        const auto say = [&](const std::string &name, const std::string &wrong) { ++all; if (!wrong.empty()) { ++bad; printf("%s: %s\n", name.c_str(), wrong.c_str()); } };
        const auto program = [&](const std::string &source, std::string &wrong) -> id<MTLComputePipelineState> {
            NSError *e = nil; id<MTLLibrary> l = [dev newLibraryWithSource:@(("#include <metal_stdlib>\nusing namespace metal;\nconstexpr sampler s(filter::nearest, mip_filter::nearest, address::clamp_to_edge);\n" + source).c_str()) options:nil error:&e];
            id<MTLComputePipelineState> p = l ? [dev newComputePipelineStateWithFunction:[l newFunctionWithName:@"k"] error:&e] : nil; if (!p) wrong = e.localizedDescription.UTF8String; return p;
        };
        for (auto &c : cases) for (int way = 0; way < 3; ++way) @autoreleasepool {
            const std::string name = std::string(c.name) + (way == 0 ? ", each thread's own" : way == 1 ? ", the same for all" : ", fixed"); if (name.find(part) == std::string::npos) continue;
            const char *pick = way == 0 ? "own[i]" : way == 1 ? "one" : "4"; const uint32_t one = 3; std::string wrong;
            id<MTLComputePipelineState> p = program("kernel void k(array<" + std::string(c.type) + ", 6> m [[texture(3)]], const device uint4 *in [[buffer(0)]], const device uint *own [[buffer(1)]], constant uint &one [[buffer(2)]], device float *out [[buffer(3)]], "
                "const device float *value [[buffer(4)]], uint i [[thread_position_in_grid]]) { uint4 a = in[i]; uint w = " + pick + "; float v = value[i], r = v; " + c.body + " out[i] = r; }\n", wrong);
            if (!p) { say(name, wrong); continue; }
            NSArray *list = c.writes ? make(c.shape == 5 ? MTLTextureTypeCube : MTLTextureType2D, c.shape == 5 ? 6 : 1, 1, MTLPixelFormatR32Float, false) : shapes[c.shape];
            std::vector<Ask> want = asks; for (Ask &a : want) { if (way) a.which = way == 1 ? one : 4; } for (uint32_t i = 0; i < kThreads; ++i) ((float *)value.contents)[i] = c.writes ? c.want(want[i]) : -1;
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:in offset:0 atIndex:0]; [e setBuffer:own offset:0 atIndex:1]; [e setBytes:&one length:4 atIndex:2];
            [e setBuffer:out offset:0 atIndex:3]; [e setBuffer:value offset:0 atIndex:4]; for (uint32_t t = 0; t < kMany; ++t) [e setTexture:list[t] atIndex:3 + t]; [e dispatchThreads:MTLSizeMake(kThreads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.error) { say(name, cb.error.localizedDescription.UTF8String); continue; }
            uint32_t off = 0; char text[160] = "";
            for (uint32_t i = 0; i < kThreads; ++i) {
                float got = ((float *)out.contents)[i], should = c.want(want[i]); const Ask &a = want[i];
                if (c.writes) { if (!strcmp(c.name, "write level 2") && a.level != 2) continue; const bool leveled = strstr(c.name, "level") != nullptr; const uint32_t l = leveled ? a.level : 0;
                    [(id<MTLTexture>)list[a.which] getBytes:&got bytesPerRow:kSide * 4 bytesPerImage:0 fromRegion:MTLRegionMake2D(a.x, a.y, 1, 1) mipmapLevel:l slice:c.shape == 5 ? a.layer : 0];
                    if (c.shape != 5) should = got == 0 ? should : float(int(should - 1) & ~(7 << 7)) + 1, got = got == 0 ? 0 : float(int(got - 1) & ~(7 << 7)) + 1; }      // two threads may write one texel: only the layer in their values can differ
                if (got != should && !off++) snprintf(text, sizeof text, "thread %u (texture %u, level %u, layer %u, at %u %u) got %g, not %g", i, a.which, a.level, a.layer, a.x, a.y, got, should);
            }
            say(name, off ? std::to_string(off) + " wrong, " + text : "");
        }
        // Drawn: the level comes from the distance to the neighbours' coordinates, and neighbours may take another texture. One large triangle with a texture for each pixel,
        // or for blocks that cut through the 2 x 2 pixels of a derivative, and 484 small squares with one each. From an argument buffer too.
        for (int from = 0; from < 2; ++from) for (int way = 0; way < 5; ++way) for (int level = 0; level < 3; ++level) for (int how = 0; how < 4; ++how) @autoreleasepool {
            const char *ways[] = {"each pixel's own", "blocks of three", "small squares", "the same for all", "one in each branch"}, *hows[] = {", ", " by a bias, ", " given, ", " read, "}; const std::string name = std::string(from ? "argument buffer, " : "") + "drawn, level " + std::to_string(level) + hows[how] + ways[way]; if (name.find(part) == std::string::npos) continue;
            std::string wrong; NSError *err = nil; const uint32_t side = 66; const float params[] = {float(1 << level) / 8 / (how == 1 ? 2 : 1), 1, float(level), 0};      // a step of one texel of that level a pixel; with a bias of 1 half of it
            const std::string pick = way == 0 ? "(p.x * 3 + p.y * 5) % 6" : way == 1 ? "(p.x / 3 + p.y / 3 * 4) % 6" : way == 2 ? "in.own" : "uint(q.y) * 4", call = how == 0 ? ".sample(s, in.uv)" : how == 1 ? ".sample(s, in.uv, bias(1.0f))" : how == 2 ? ".sample(s, in.uv, level(q.z))" : ".read(uint2(fract(in.uv) * float(8 >> uint(q.z))), uint(q.z))", m = from ? "m.t" : "m", list = from ? "constant List &m [[buffer(1)]]" : "array<texture2d<float>, 6> m [[texture(3)]]";
            id<MTLLibrary> l = [dev newLibraryWithSource:@(("#include <metal_stdlib>\nusing namespace metal;\nconstexpr sampler s(filter::nearest, mip_filter::nearest, address::repeat);\nstruct List { array<texture2d<float>, 6> t; };\nstruct V { float4 at [[position]]; float2 uv; uint own [[flat]]; };\n"
                "vertex V v(uint n [[vertex_id]], uint i [[instance_id]], constant float4 &q [[buffer(0)]]) { float2 c = " + std::string(way == 2 || way == 4 ? "float2(i % 22, i / 22) * 3 + float2(n & 1, n >> 1) * 3" : "float2(n == 1 ? 2 : 0, n == 2 ? 2 : 0) * 66") + ";\n"
                "  return {float4(c / 33 - 1, 0, 1) * float4(1, -1, 1, 1), c * q.x, (i * 7) % 6}; }\nfragment float4 f(V in [[stage_in]], " + list + ", constant float4 &q [[buffer(0)]]) { uint2 p = uint2(in.at.xy); uint w = " + (way == 4 ? "uint(q.y)" : pick) + "; " + (way == 4 ? "float4 r = 0; if (in.own & 1) { r = " + m + "[(w * 7 + 4) % 6]" + call + "; r.y = 1; } else if (in.own & 2) { r = " + m + "[(w * 5 + 3) % 6]" + call + "; r.z = 1; } else r = " + m + "[w]" + call + "; return r; }\n" : "return " + m + "[w]" + call + "; }\n")).c_str()) options:nil error:&err];
            MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [l newFunctionWithName:@"v"]; d.fragmentFunction = [l newFunctionWithName:@"f"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatR32Float; id<MTLRenderPipelineState> p = l ? [dev newRenderPipelineStateWithDescriptor:d error:&err] : nil;
            if (!p) { say(name, err.localizedDescription.UTF8String); continue; }
            MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:side height:side mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModeShared; id<MTLTexture> to = [dev newTextureWithDescriptor:t];
            MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:r]; [e setRenderPipelineState:p];
            [e setVertexBytes:params length:16 atIndex:0]; [e setFragmentBytes:params length:16 atIndex:0]; id<MTLBuffer> table = [dev newBufferWithLength:64 options:0]; for (uint32_t n = 0; n < kMany; ++n) { id<MTLTexture> x = shapes[0][n]; [e setFragmentTexture:x atIndex:3 + n]; ((MTLResourceID *)table.contents)[n] = x.gpuResourceID; [e useResource:x usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; }
            [e setFragmentBuffer:table offset:0 atIndex:1]; if (way == 2 || way == 4) [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:484]; else [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.error) { say(name, cb.error.localizedDescription.UTF8String); continue; }
            std::vector<float> got(side * side); [to getBytes:got.data() bytesPerRow:side * 4 fromRegion:MTLRegionMake2D(0, 0, side, side) mipmapLevel:0]; uint32_t off = 0; char text[160] = "";
            for (uint32_t y = 0; y < side; ++y) for (uint32_t x = 0; x < side; ++x) {
                const uint32_t own = (x / 3 + y / 3 * 22) * 7 % 6, w = way == 4 ? (own & 1 ? 5 : own & 2 ? 2 : 1) : way == 0 ? (x * 3 + y * 5) % 6 : way == 1 ? (x / 3 + y / 3 * 4) % 6 : way == 2 ? own : 4, edge = 8 >> level; const float step = params[0] * edge, want = texel(w, level, 0, uint32_t((x + 0.5f) * step) % edge, uint32_t((y + 0.5f) * step) % edge);
                if (got[y * side + x] != want && !off++) snprintf(text, sizeof text, "at %u %u got %g, not %g", x, y, got[y * side + x], want);
            }
            say(name, off ? std::to_string(off) + " wrong, " + text : "");
        }
        // Samplers: outside of the texture the edge, a black border or the other side.
        for (int way = 0; way < 4; ++way) @autoreleasepool {
            const char *ways2[] = {"samplers, each thread's own", "samplers, the same for all", "samplers, chosen by a condition", "samplers, one in each branch"}; const std::string name = ways2[way]; if (name.find(part) == std::string::npos) continue; std::string wrong; const uint32_t one = 2; id<MTLSamplerState> ways[3];
            const MTLSamplerAddressMode modes[] = {MTLSamplerAddressModeClampToEdge, MTLSamplerAddressModeClampToZero, MTLSamplerAddressModeRepeat}; for (int n = 0; n < 3; ++n) { MTLSamplerDescriptor *d = [MTLSamplerDescriptor new]; d.sAddressMode = d.tAddressMode = modes[n]; ways[n] = [dev newSamplerStateWithDescriptor:d]; }
            id<MTLComputePipelineState> p = program("kernel void k(texture2d<float> m [[texture(0)]], " + std::string(way < 2 ? "array<sampler, 3> q [[sampler(2)]]" : "sampler a [[sampler(2)]], sampler b [[sampler(3)]], sampler c [[sampler(4)]]") + ", const device uint4 *in [[buffer(0)]], constant uint &one [[buffer(2)]], device float *out [[buffer(3)]], uint i [[thread_position_in_grid]]) "
                "{ float2 at = (float2(in[i].zw) + 0.5f) / 8.0f + float2(1, 0); float r; " + (way == 0 ? "r = m.sample(q[i % 3], at).x;" : way == 1 ? "r = m.sample(q[one], at).x;" : way == 2 ? "sampler s = i % 3 == 0 ? a : i % 3 == 1 ? b : c; r = m.sample(s, at).x;"
                : "if (i % 3 == 0) r = m.sample(a, at).x; else if (i % 3 == 1) r = m.sample(b, at).x; else r = m.sample(c, at).x;") + " out[i] = r; }\n", wrong);
            if (!p) { say(name, wrong); continue; }
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:in offset:0 atIndex:0]; [e setBytes:&one length:4 atIndex:2]; [e setBuffer:out offset:0 atIndex:3]; [e setTexture:shapes[0][5] atIndex:0];
            for (int n = 0; n < 3; ++n) [e setSamplerState:ways[n] atIndex:2 + n]; [e dispatchThreads:MTLSizeMake(kThreads, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; uint32_t off = 0;
            for (uint32_t i = 0; i < kThreads; ++i) { const Ask &a = asks[i]; const uint32_t n = way == 1 ? one : i % 3; off += ((float *)out.contents)[i] != (n == 0 ? texel(5, 0, 0, 7, a.y) : n == 1 ? 0 : texel(5, 0, 0, a.x, a.y)); }
            say(name, off ? std::to_string(off) + " wrong" : "");
        }
        printf("%s: %d of %d cases wrong\n", dev.name.UTF8String, bad, all); return bad > 0;
    }
}

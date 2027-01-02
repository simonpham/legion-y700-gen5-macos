// barytest: [[barycentric_coord]], how far a pixel is from each of its triangle's corners. Every corner also carries a number of its own (1,0,0), (0,1,0) or (0,0,1) that the
// chip spreads over the triangle the usual way; both have to agree at every pixel. Lists, strips, indices, shuffled corners, both directions, depth, several samples, several kinds
// of reading. Triangles are told apart by their number. An M1 Pro takes the middle of the pixel for centroid_..., too, and for sample_... when
// the shader also reads something in the middle; the corners' own numbers don't. Both count as right.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal tools/barytest/barytest.mm -o barytest && ./barytest [say]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
struct Out { float4 p [[position]]; float3 mine [[user(mine), KIND]]; float3 middle [[user(middle), MIDDLE]]; float2 more [[user(more)]]; };
vertex Out vs(uint v [[vertex_id]], uint i [[instance_id]], const device float4 *places [[buffer(0)]]) {
    Out o; o.p = places[v]; o.p.x += i * 0.01f * o.p.w; o.middle = o.mine = float3(v % 3 == 0, v % 3 == 1, v % 3 == 2); o.more = float2(v, 7); return o;
}
struct Found { float4 chip [[color(0)]]; float4 mine [[color(1)]]; float4 middle [[color(2)]]; };
fragment Found fs(Out in [[stage_in]], float3 b [[barycentric_coord, KIND]], uint t [[primitive_id]]) { return {float4(b, t + 1), float4(in.mine, in.more.y), float4(in.middle, 1)}; }
fragment Found two(Out in [[stage_in]], float2 b [[barycentric_coord, KIND]], uint t [[primitive_id]]) { return {float4(b, 1 - b.x - b.y, t + 1), float4(in.mine, in.more.y), float4(in.middle, 1)}; }
)";

static const unsigned kSide = 96;

int main(int argc, char **argv)
{
    const bool say = argc > 1;
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice(); NSError *error = nil; id<MTLCommandQueue> queue = [device newCommandQueue];
        printf("supportsShaderBarycentricCoordinates: %s\n", device.supportsShaderBarycentricCoordinates ? "yes" : "no");
        static const char *const kinds[] = {"center_perspective", "center_no_perspective", "centroid_perspective", "centroid_no_perspective", "sample_perspective", "sample_no_perspective"};
        unsigned cases = 0, wrong = 0; unsigned long pixels = 0, middles = 0; double largest = 0;
        for (const char *kind : kinds) for (const char *name : {"fs", "two"}) {
            MTLCompileOptions *o = [MTLCompileOptions new]; o.preprocessorMacros = @{@"KIND": @(kind), @"MIDDLE": strstr(kind, "no_") ? @"center_no_perspective" : @"center_perspective"};
            id<MTLLibrary> library = [device newLibraryWithSource:kSource options:o error:&error];
            if (!library) { printf("%s\n", error.localizedDescription.UTF8String); return 2; }
            for (unsigned samples : {1u, 4u}) for (int depth = 0; depth < 3; ++depth) for (int shape = 0; shape < 6; ++shape) {
                static const char *const shapes[] = {"list", "list, other direction", "indexed list", "strip", "indexed strip", "six copies"}, *const depths[] = {"flat", "deep", "cut by the eye"};
                const std::string what = std::string(kind) + (name[0] == 't' ? " (two numbers)" : "") + ", " + std::to_string(samples) + (samples == 1 ? " sample, " : " samples, ") + depths[depth] + ", " + shapes[shape];
                ++cases;
                // Corners: a wheel of triangles around the middle for lists, a band for strips. The third number of a corner is its w.
                std::vector<float> places; std::vector<uint16_t> index; std::vector<unsigned> order;   // order: three corners for each triangle
                auto corner = [&](float x, float y, float w) { places.insert(places.end(), {x * w, y * w, 0.5f * w, w}); };
                srand(shape * 7 + depth);
                auto deep = [&] { return depth == 0 ? 1.0f : depth == 1 ? 0.5f + 3.5f * (rand() % 1000) / 1000 : 0.4f + 5.0f * (rand() % 1000) / 1000; };
                const bool strip = shape == 3 || shape == 4; const unsigned triangles = 12;
                if (strip) {
                    for (unsigned n = 0; n < triangles + 2; ++n) corner(-0.95f + 1.9f * n / (triangles + 1), (n & 1 ? 0.9f : -0.9f) * (0.6f + 0.4f * (n % 3) / 2), deep());
                    for (unsigned n = 0; n < triangles; ++n) order.insert(order.end(), {n, n + 1 + (n & 1), n + 2 - (n & 1)});
                } else {
                    for (unsigned n = 0; n < triangles; ++n) {
                        float at[3][2] = {{0, 0}, {std::cos(n * 0.5236f) * 0.95f, std::sin(n * 0.5236f) * 0.95f}, {std::cos((n + 1) * 0.5236f) * 0.95f, std::sin((n + 1) * 0.5236f) * 0.95f}};
                        if (shape == 1) std::swap(at[1], at[2]);
                        for (unsigned c = 0; c < 3; ++c) corner(at[(c + n) % 3][0], at[(c + n) % 3][1], deep());
                        order.insert(order.end(), {n * 3, n * 3 + 1, n * 3 + 2});
                    }
                }
                if (depth == 2) for (size_t n = 3; n < places.size(); n += 20) places[n] = -0.3f;   // a corner behind the eye: the chip cuts the triangle and starts new corners
                if (shape == 2) { for (unsigned t = 0; t < triangles; ++t) for (unsigned c = 0; c < 3; ++c) index.push_back(uint16_t(order[((t * 5) % triangles) * 3 + (c + t) % 3])); order.assign(index.begin(), index.end()); }
                if (shape == 4) for (unsigned n = 0; n < triangles + 2; ++n) index.push_back(uint16_t(n));
                MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new]; d.vertexFunction = [library newFunctionWithName:@"vs"]; d.fragmentFunction = [library newFunctionWithName:@(name)];
                for (unsigned n = 0; n < 3; ++n) d.colorAttachments[n].pixelFormat = MTLPixelFormatRGBA32Float; d.rasterSampleCount = samples;
                id<MTLRenderPipelineState> pipeline = [device newRenderPipelineStateWithDescriptor:d error:&error];
                if (!pipeline) { ++wrong; printf("%-80s refused: %s\n", what.c_str(), error.localizedDescription.UTF8String); continue; }
                MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; id<MTLBuffer> back[3];
                for (unsigned n = 0; n < 3; ++n) {
                    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:kSide height:kSide mipmapped:NO];
                    t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate; if (samples > 1) t.textureType = MTLTextureType2DMultisample, t.sampleCount = samples;
                    p.colorAttachments[n].texture = [device newTextureWithDescriptor:t]; p.colorAttachments[n].loadAction = MTLLoadActionClear; p.colorAttachments[n].clearColor = MTLClearColorMake(0, 0, 0, 0);
                    p.colorAttachments[n].storeAction = MTLStoreActionStore; back[n] = [device newBufferWithLength:kSide * kSide * 16 * samples options:0];
                }
                id<MTLCommandBuffer> c = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p];
                [e setRenderPipelineState:pipeline]; [e setVertexBuffer:[device newBufferWithBytes:places.data() length:places.size() * 4 options:0] offset:0 atIndex:0];
                const MTLPrimitiveType type = strip ? MTLPrimitiveTypeTriangleStrip : MTLPrimitiveTypeTriangle;
                if (index.empty()) [e drawPrimitives:type vertexStart:0 vertexCount:places.size() / 4 instanceCount:shape == 5 ? 6 : 1];
                else [e drawIndexedPrimitives:type indexCount:index.size() indexType:MTLIndexTypeUInt16 indexBuffer:[device newBufferWithBytes:index.data() length:index.size() * 2 options:0] indexBufferOffset:0];
                [e endEncoding];
                // Every sample as it is, by a small program: a picture of several samples cannot be copied to a buffer.
                static id<MTLLibrary> readers; if (!readers) readers = [device newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\n"
                    "kernel void one(texture2d<float> t [[texture(0)]], device float4 *out [[buffer(0)]], uint2 at [[thread_position_in_grid]]) { out[at.y * 96 + at.x] = t.read(at); }\n"
                    "kernel void four(texture2d_ms<float> t [[texture(0)]], device float4 *out [[buffer(0)]], uint2 at [[thread_position_in_grid]]) { for (uint s = 0; s < 4; ++s) out[(at.y * 96 + at.x) * 4 + s] = t.read(at, s); }\n" options:nil error:&error];
                id<MTLComputeCommandEncoder> k = [c computeCommandEncoder]; [k setComputePipelineState:[device newComputePipelineStateWithFunction:[readers newFunctionWithName:samples == 1 ? @"one" : @"four"] error:&error]];
                for (unsigned n = 0; n < 3; ++n) { [k setTexture:p.colorAttachments[n].texture atIndex:0]; [k setBuffer:back[n] offset:0 atIndex:0]; [k dispatchThreads:MTLSizeMake(kSide, kSide, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; }
                [k endEncoding]; [c commit]; [c waitUntilCompleted];
                const float (*chip)[4] = (const float (*)[4])back[0].contents, (*mine)[4] = (const float (*)[4])back[1].contents, (*middle)[4] = (const float (*)[4])back[2].contents;
                unsigned bad = 0, seen = 0; double most = 0; char first[200] = "";
                for (unsigned n = 0; n < kSide * kSide * samples; ++n) {
                    if (chip[n][3] == 0) continue;
                    const unsigned t = unsigned(chip[n][3]) - 1; ++seen;
                    if (t >= triangles) { ++bad; continue; }
                    const auto from = [&](const float (*is)[4]) { double o = 0; for (unsigned a = 0; a < 3; ++a) o = std::max(o, double(std::fabs(chip[n][a] - is[n][order[t * 3 + a] % 3]))); return o; };
                    double off = from(mine);
                    if (off > 0.002 && from(middle) <= 0.002) { off = from(middle); ++middles; }
                    if (!(off == off)) off = 1e9;
                    if (mine[n][3] < 6.99f || mine[n][3] > 7.01f) off = 1e9;
                    most = std::max(most, off);
                    if (off > 0.002 && !bad++) snprintf(first, sizeof first, ", first at %u,%u triangle %u: chip %.4f %.4f %.4f, corners %u %u %u carry %.4f %.4f %.4f", n / samples % kSide, n / samples / kSide, t, chip[n][0], chip[n][1], chip[n][2],
                        order[t * 3] % 3, order[t * 3 + 1] % 3, order[t * 3 + 2] % 3, mine[n][0], mine[n][1], mine[n][2]);
                }
                pixels += seen; if (!bad) largest = std::max(largest, most);
                const bool fine = !bad && seen > 1000 && c.status == MTLCommandBufferStatusCompleted; wrong += !fine;
                if (!fine || say) printf("%-80s %s %u of %u wrong, at most %.5f%s\n", what.c_str(), fine ? "ok   " : "WRONG", bad, seen, most, first);
            }
        }
        printf("%s: %u of %u cases wrong, %lu places looked at, the right ones at most %.6f off; %lu places taken in the middle of their pixel instead\n", device.name.UTF8String, wrong, cases, pixels, largest, middles);
        return wrong != 0;
    }
}

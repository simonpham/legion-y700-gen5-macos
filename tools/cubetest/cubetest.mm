// tools/cubetest: single texels by coordinates, face or layer and level: read and written in shaders, for cubes, arrays of cubes, 2D, arrays and 3D textures.
// Compute and pixel shaders, textures bound and in an argument buffer, levels that the shader names and levels it works out. Every texel says where it is, so a
// wrong one tells what was mixed up.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal cubetest.mm -o cubetest
//   cubetest [NAMEPART]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstdio>
#include <cstring>
#include <initializer_list>
#include <string>
#include <vector>
struct Kind { const char *name, *type, *body; MTLTextureType is; int layers; bool write, depth; };
// a: x, y, face or layer or slice, level. An array of cubes uses its second cube.
static const Kind kinds[] = {
    {"read a cube", "texturecube<float>", "t.read(a.xy, a.z, a.w)", MTLTextureTypeCube, 6, false, false},
    {"read a cube, read only", "texturecube<float, access::read>", "t.read(a.xy, a.z, a.w)", MTLTextureTypeCube, 6, false, false},
    {"read an array of cubes", "texturecube_array<float>", "t.read(a.xy, a.z, 1, a.w)", MTLTextureTypeCubeArray, 12, false, false},
    {"read a depth cube", "depthcube<float>", "float4(t.read(a.xy, a.z, a.w))", MTLTextureTypeCube, 6, false, true},
    {"read depth cubes", "depthcube_array<float>", "float4(t.read(a.xy, a.z, 1, a.w))", MTLTextureTypeCubeArray, 12, false, true},
    {"read a 2d array", "texture2d_array<float>", "t.read(a.xy, a.z, a.w)", MTLTextureType2DArray, 6, false, false},
    {"read a 3d texture", "texture3d<float>", "t.read(a.xyz, a.w)", MTLTextureType3D, 6, false, false},
    {"write a cube", "texturecube<float, access::write>", "t.write(v, a.xy, a.z, LEVEL)", MTLTextureTypeCube, 6, true, false},
    {"write an array of cubes", "texturecube_array<float, access::write>", "t.write(v, a.xy, a.z, 1, LEVEL)", MTLTextureTypeCubeArray, 12, true, false},
    {"write a 2d texture", "texture2d<float, access::write>", "t.write(v, a.xy, LEVEL)", MTLTextureType2D, 1, true, false},
    {"write a 2d array", "texture2d_array<float, access::write>", "t.write(v, a.xy, a.z, LEVEL)", MTLTextureType2DArray, 6, true, false},
    {"write a 3d texture", "texture3d<float, access::write>", "t.write(v, a.xyz, LEVEL)", MTLTextureType3D, 6, true, false},
};
static int depthOf(const Kind &k, int m) { return k.is == MTLTextureType3D ? std::max(1, k.layers >> m) : k.layers; }
static float mark(int x, int y, int f, int m) { return (float)(((m * 16 + f) * 128 + y) * 128 + x) / 1048576.f; }
int main(int argc, char **argv) { @autoreleasepool {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; int bad = 0, all = 0; const char *part = argc > 1 ? argv[1] : "";
    MTLTextureDescriptor *jd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
    id<MTLTexture> junk = [d newTextureWithDescriptor:jd];   // bound behind the shader's own, where it does not look
    MTLTextureDescriptor *rd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:128 height:128 mipmapped:NO]; rd.usage = MTLTextureUsageRenderTarget; rd.storageMode = MTLStorageModePrivate;
    id<MTLTexture> target = [d newTextureWithDescriptor:rd];
    for (const Kind &c : kinds) for (int pixel = 0; pixel < 2; ++pixel) for (int inBuffer = 0; inBuffer < 2; ++inBuffer) for (int named = 0; named < (c.write ? 2 : 1); ++named) {
        const std::string name = std::string(c.name) + (pixel ? ", pixel" : "") + (inBuffer ? ", argument buffer" : "") + (named ? ", named level" : "");
        if (!strstr(name.c_str(), part)) continue;
        std::string s = "#include <metal_stdlib>\nusing namespace metal;\nstruct B { " + std::string(c.type) + " t; };\nstruct V { float4 at [[position]]; };\n"
            "vertex V vs(uint i [[vertex_id]]) { return {float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1)}; }\n";
        const std::string tex = inBuffer ? "constant B &b [[buffer(2)]]" : std::string(c.type) + " t [[texture(0)]]", get = inBuffer ? std::string(c.type) + " t = b.t; " : "";
        std::string body = c.body;
        if (c.write) {
            std::string w; const size_t at = body.find("LEVEL");
            if (named) { w = "switch (a.w) { "; for (int m = 0; m < 4; ++m) { std::string o = body; o.replace(at, 5, std::to_string(m)); w += "case " + std::to_string(m) + ": " + o + "; break; "; } w += "}"; }
            else { w = body; w.replace(at, 5, "a.w"); w += ";"; }
            body = "const float4 v = float4(p.w, 1, 2, 3) + float4(((float)(((p.w * 16 + p.z) * 128 + a.y) * 128 + a.x)) / 1048576.f - p.w, 0, 0, 0); " + w;
            const std::string args = tex + ", constant uint4 &p [[buffer(1)]], ";
            s += pixel ? "fragment void fs(V in [[stage_in]], " + args.substr(0, args.size() - 2) + ") { " + get + "const uint4 a = uint4(uint2(in.at.xy), p.z % 6, p.w); " + body + " }\n"
                       : "kernel void cs(" + args + "uint2 g [[thread_position_in_grid]]) { " + get + "const uint4 a = uint4(g, p.z % 6, p.w); " + body + " }\n";
        } else {
            const std::string args = tex + ", constant uint4 *p [[buffer(1)]], ";
            s += pixel ? "fragment float4 fs(V in [[stage_in]], " + args.substr(0, args.size() - 2) + ") { " + get + "const uint4 a = p[uint(in.at.y) * 64 + uint(in.at.x)]; return " + body + "; }\n"
                       : "kernel void cs(" + args + "device float4 *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { " + get + "const uint4 a = p[i]; o[i] = " + body + "; }\n";
        }
        NSError *e = nil; id<MTLLibrary> l = [d newLibraryWithSource:@(s.c_str()) options:nil error:&e]; if (!l) { printf("%s\n%s\n", s.c_str(), e.localizedDescription.UTF8String); return 2; }
        id<MTLComputePipelineState> cp = nil; id<MTLRenderPipelineState> rp = nil;
        if (pixel) { MTLRenderPipelineDescriptor *x = [MTLRenderPipelineDescriptor new]; x.vertexFunction = [l newFunctionWithName:@"vs"]; x.fragmentFunction = [l newFunctionWithName:@"fs"]; x.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float; if (c.write) x.colorAttachments[0].writeMask = 0; rp = [d newRenderPipelineStateWithDescriptor:x error:&e]; }
        else cp = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"cs"] error:&e];
        for (int size : {8, 64, 100}) for (int store = 0; store < 2; ++store) for (int levels : {1, 4}) {
            if (c.depth && (!store || levels > 1)) continue;
            ++all; if (!cp && !rp) { printf("%-52s no pipeline: %s\n", name.c_str(), e.localizedDescription.UTF8String); ++bad; continue; }
            const int bp = c.depth ? 4 : 16, first = c.layers == 12 ? 6 : 0;
            MTLTextureDescriptor *td = [MTLTextureDescriptor new]; td.textureType = c.is; td.width = td.height = size; td.mipmapLevelCount = levels; td.pixelFormat = c.depth ? MTLPixelFormatDepth32Float : MTLPixelFormatRGBA32Float;
            if (c.is == MTLTextureType3D) td.depth = c.layers; else td.arrayLength = c.is == MTLTextureType2DArray ? c.layers : std::max(1, c.layers / 6);
            td.storageMode = store ? MTLStorageModePrivate : MTLStorageModeShared; td.usage = c.write ? MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite : MTLTextureUsageShaderRead;
            id<MTLTexture> t = [d newTextureWithDescriptor:td]; if (!t) { printf("%-52s %3d: no texture\n", name.c_str(), size); ++bad; continue; }
            id<MTLBuffer> ab = [d newBufferWithLength:64 options:0]; *(MTLResourceID *)ab.contents = t.gpuResourceID;
            id<MTLBuffer> p = [d newBufferWithLength:16 * 4096 options:0], o = [d newBufferWithLength:16 * 4096 options:0]; uint32_t *u = (uint32_t *)p.contents;
            long wrong = 0, seen = 0; char text[200] = "";
            auto look = [&](const float *r, int x, int y, int f, int m) {
                ++seen; const float want = mark(x, y, f, m); if (r[0] == want && (c.depth || (r[1] == 1 && r[2] == 2 && r[3] == 3))) return;
                if (!wrong++) { const int g = (int)(r[0] * 1048576.f + .5f); snprintf(text, sizeof text, "%d,%d of %d level %d is %d,%d of %d level %d (%g %g)", x, y, f, m, g & 127, g >> 7 & 127, g >> 14 & 15, g >> 18, r[0], c.depth ? 0 : r[1]); } };
            // pieces of memory, one for each layer (or a 3D level's slices) and level
            auto copy = [&](id<MTLCommandBuffer> cb, bool in) {
                std::vector<id<MTLBuffer>> b; const bool solid = c.is == MTLTextureType3D; id<MTLBlitCommandEncoder> bl = store || !in ? [cb blitCommandEncoder] : nil;
                for (int f = 0; f < (solid ? 1 : c.layers); ++f) for (int m = 0; m < levels; ++m) {
                    const int n = size >> m, deep = solid ? depthOf(c, m) : 1; id<MTLBuffer> x = [d newBufferWithLength:(NSUInteger)n * n * bp * deep options:0]; b.push_back(x); float *v = (float *)x.contents;
                    if (in) for (int z = 0; z < deep; ++z) for (int y = 0; y < n; ++y) for (int k = 0; k < n; ++k, v += bp / 4) { v[0] = mark(k, y, f + z, m); if (!c.depth) { v[1] = 1; v[2] = 2; v[3] = 3; } }
                    if (in && store) [bl copyFromBuffer:x sourceOffset:0 sourceBytesPerRow:n * bp sourceBytesPerImage:n * n * bp sourceSize:MTLSizeMake(n, n, deep) toTexture:t destinationSlice:f destinationLevel:m destinationOrigin:MTLOriginMake(0, 0, 0)];
                    else if (in) [t replaceRegion:MTLRegionMake3D(0, 0, 0, n, n, deep) mipmapLevel:m slice:f withBytes:x.contents bytesPerRow:n * bp bytesPerImage:solid ? n * n * bp : 0];
                    else [bl copyFromTexture:t sourceSlice:f sourceLevel:m sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(n, n, deep) toBuffer:x destinationOffset:0 destinationBytesPerRow:n * bp destinationBytesPerImage:n * n * bp];
                }
                [bl endEncoding]; return b; };
            auto run = [&](id<MTLCommandBuffer> cb, void (^each)(id enc)) {
                id enc;
                if (pixel) { MTLRenderPassDescriptor *x = [MTLRenderPassDescriptor new]; x.colorAttachments[0].texture = target; x.colorAttachments[0].loadAction = MTLLoadActionClear; x.colorAttachments[0].storeAction = MTLStoreActionStore; id<MTLRenderCommandEncoder> r = [cb renderCommandEncoderWithDescriptor:x]; enc = r;
                    [r setRenderPipelineState:rp]; if (inBuffer) { [r setFragmentBuffer:ab offset:0 atIndex:2]; [r useResource:t usage:c.write ? MTLResourceUsageRead | MTLResourceUsageWrite : MTLResourceUsageRead stages:MTLRenderStageFragment]; } else { for (int i = 1; i < 7; ++i) [r setFragmentTexture:junk atIndex:i]; [r setFragmentTexture:t atIndex:0]; } [r setFragmentBuffer:p offset:0 atIndex:1]; }
                else { id<MTLComputeCommandEncoder> k = [cb computeCommandEncoder]; enc = k; [k setComputePipelineState:cp]; if (inBuffer) { [k setBuffer:ab offset:0 atIndex:2]; [k useResource:t usage:c.write ? MTLResourceUsageRead | MTLResourceUsageWrite : MTLResourceUsageRead]; } else { for (int i = 1; i < 7; ++i) [k setTexture:junk atIndex:i]; [k setTexture:t atIndex:0]; } [k setBuffer:p offset:0 atIndex:1]; if (!c.write) [k setBuffer:o offset:0 atIndex:0]; }
                each(enc); [enc endEncoding]; };
            id<MTLCommandBuffer> cb = [q commandBuffer];
            if (!c.write) {
                copy(cb, true);
                for (int i = 0; i < 4096; ++i) { const int m = (i / 6) % levels, n = size >> m; u[4 * i] = (i * 7) % n; u[4 * i + 1] = (i * 5 + i / 11) % n; u[4 * i + 2] = (i % 6) % std::max(1, std::min(6, depthOf(c, m))); u[4 * i + 3] = m; }
                run(cb, ^(id enc) { if (pixel) { [enc setViewport:(MTLViewport){0, 0, 64, 64, 0, 1}]; [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } else [enc dispatchThreads:MTLSizeMake(4096, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; });
                if (pixel) { id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder]; [bl copyFromTexture:target sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(64, 64, 1) toBuffer:o destinationOffset:0 destinationBytesPerRow:1024 destinationBytesPerImage:65536]; [bl endEncoding]; }
                [cb commit]; [cb waitUntilCompleted];
                for (int i = 0; i < 4096; ++i) look((const float *)o.contents + 4 * i, u[4 * i], u[4 * i + 1], u[4 * i + 2] + first, u[4 * i + 3]);
            } else {
                run(cb, ^(id enc) { for (int m = levels - 1; m >= 0; --m) for (int f = first; f < (c.is == MTLTextureType3D ? depthOf(c, m) : c.layers); ++f) { const int n = size >> m; const uint32_t at[4] = {0, 0, (uint32_t)f, (uint32_t)m};
                    if (pixel) { [enc setFragmentBytes:at length:16 atIndex:1]; [enc setViewport:(MTLViewport){0, 0, (double)n, (double)n, 0, 1}]; [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; }
                    else { [enc setBytes:at length:16 atIndex:1]; [enc dispatchThreads:MTLSizeMake(n, n, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; } } });
                const auto b = copy(cb, false); [cb commit]; [cb waitUntilCompleted]; size_t i = 0;
                for (int f = 0; f < (c.is == MTLTextureType3D ? 1 : c.layers); ++f) for (int m = 0; m < levels; ++m, ++i) { const int n = size >> m, deep = c.is == MTLTextureType3D ? depthOf(c, m) : 1; const float *r = (const float *)b[i].contents; if (f < first) continue; for (int z = 0; z < deep; ++z) for (int y = 0; y < n; ++y) for (int x = 0; x < n; ++x, r += 4) look(r, x, y, f + z, m); }
            }
            if (cb.error) { snprintf(text, sizeof text, "%s", cb.error.localizedDescription.UTF8String); if (!wrong) wrong = 1; }
            bad += wrong != 0; if (wrong) printf("%-52s %3d %s, %d level%s: %ld of %ld texels wrong; %s\n", name.c_str(), size, store ? "private" : "shared", levels, levels > 1 ? "s" : "", wrong, seen, text);
        }
    }
    printf("%s: %d of %d ways wrong\n", d.name.UTF8String, bad, all); return bad != 0;
} }

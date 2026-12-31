// tools/lookuptest: what a program gets when it looks into a texture: every kind of texture, every rule for the edges, filters, levels, offsets, gathers, comparisons with
// depth, sizes. 1024 places each, inside and outside. The results go into a file, and two files (an Apple chip's and the tablet's) are compared.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Metal -framework Foundation lookuptest.mm -o lookuptest
//   lookuptest OUT [NAMEPART]        lookuptest compare A B [TOLERANCE]        lookuptest show A B "CASE" [TOLERANCE]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <map>
#include <string>
#include <vector>

static const uint32_t N = 1024;
struct Case { std::string name; std::vector<float> v; };   // four numbers a place; kept as halves
static bool save(const char *file, const std::vector<Case> &all) {
    FILE *f = fopen(file, "wb"); if (!f) return false;
    for (const Case &c : all) { const uint32_t n = uint32_t(c.name.size()), m = uint32_t(c.v.size()); fwrite(&n, 4, 1, f); fwrite(c.name.data(), 1, n, f); fwrite(&m, 4, 1, f); std::vector<__fp16> h(c.v.begin(), c.v.end()); fwrite(h.data(), 2, m, f); }
    return fclose(f) == 0;
}
static std::vector<Case> load(const char *file) {
    std::vector<Case> all; FILE *f = fopen(file, "rb"); uint32_t n, m; if (!f) { fprintf(stderr, "no file %s\n", file); exit(1); }
    while (fread(&n, 4, 1, f) == 1 && n < 4096) { Case c; c.name.resize(n); if (fread(c.name.data(), 1, n, f) != n || fread(&m, 4, 1, f) != 1 || m > 1u << 24) break; std::vector<__fp16> h(m); if (fread(h.data(), 2, m, f) != m) break; c.v.assign(h.begin(), h.end()); all.push_back(c); }
    fclose(f); return all;
}
static bool same(float a, float b, float tol) { return a == b || (std::isnan(a) && std::isnan(b)) || fabsf(a - b) <= tol; }

struct Kind { const char *name, *type; int dims; bool array, cube, depth; MTLTextureType t; };
static const Kind kinds[] = {{"1d", "texture1d<float>", 1, false, false, false, MTLTextureType1D}, {"1d array", "texture1d_array<float>", 1, true, false, false, MTLTextureType1DArray},
    {"2d", "texture2d<float>", 2, false, false, false, MTLTextureType2D}, {"2d array", "texture2d_array<float>", 2, true, false, false, MTLTextureType2DArray}, {"3d", "texture3d<float>", 3, false, false, false, MTLTextureType3D},
    {"cube", "texturecube<float>", 3, false, true, false, MTLTextureTypeCube}, {"cube array", "texturecube_array<float>", 3, true, true, false, MTLTextureTypeCubeArray},
    {"depth 2d", "depth2d<float>", 2, false, false, true, MTLTextureType2D}, {"depth 2d array", "depth2d_array<float>", 2, true, false, true, MTLTextureType2DArray}, {"depth cube", "depthcube<float>", 3, false, true, true, MTLTextureTypeCube},
    {"depth cube array", "depthcube_array<float>", 3, true, true, true, MTLTextureTypeCubeArray}};

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc >= 4 && (!strcmp(argv[1], "compare") || !strcmp(argv[1], "show"))) {
            const bool show = argv[1][0] == 's'; std::map<std::string, Case> b; for (Case &c : load(argv[3])) b[c.name] = c; const char *t = show ? (argc > 5 ? argv[5] : "0") : argc > 4 ? argv[4] : "0"; const float tol = strtof(t, nullptr); int cases = 0, bad = 0;
            for (const Case &c : load(argv[2])) {
                if (show && argc > 4 && c.name != argv[4]) continue;
                ++cases; const auto it = b.find(c.name); if (it == b.end()) { printf("%-60s only in the first\n", c.name.c_str()); ++bad; continue; }
                const std::vector<float> &x = c.v, &y = it->second.v; size_t wrong = 0, first = 0; float most = 0;
                for (size_t i = 0; i < x.size() && i < y.size(); ++i) if (!same(x[i], y[i], tol)) { if (!wrong++) first = i; most = fmaxf(most, fabsf(x[i] - y[i])); }
                if (show) { const std::vector<float> &w = b[c.name.substr(0, c.name.find(':')) + ": places"].v; int n = 0; for (size_t i = 0; i + 3 < x.size() && n < 24; i += 4) { bool ok = true; for (int k = 0; k < 4; ++k) ok = ok && same(x[i + k], y[i + k], tol);
                    if (!ok && ++n) printf("%4zu at %.5g %.5g %.5g, layer and level %.4g: %.5g %.5g %.5g %.5g | %.5g %.5g %.5g %.5g\n", i / 4, w[i], w[i + 1], w[i + 2], w[i + 3], x[i], x[i + 1], x[i + 2], x[i + 3], y[i], y[i + 1], y[i + 2], y[i + 3]); } }
                else if (wrong) { ++bad; printf("%-60s %4zu numbers differ, most %.4g; at %zu: %.6g | %.6g\n", c.name.c_str(), wrong, most, first / 4, x[first], y[first]); }
            }
            printf("%d of %d cases differ\n", bad, cases); return bad != 0;
        }
        if (argc < 2) { fprintf(stderr, "lookuptest OUT [NAMEPART] | compare A B [TOLERANCE] | show A B CASE [TOLERANCE]\n"); return 2; }
        const char *only = argc > 2 ? argv[2] : ""; id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue]; std::vector<Case> all; int refused = 0;
        const uint32_t S = 16, L = 3, levels = 4;   // 16 wide, 8 high, 8 deep; a cube is 16 by 16. Powers of two: with others an M1 adds offsets wrongly on smaller levels.
        for (const Kind &k : kinds) {
            const uint32_t w = S, h = k.dims == 1 ? 1 : k.cube ? S : 8, d = k.dims == 3 && !k.cube ? 8 : 1, m = k.dims == 1 || (k.depth && (k.array || k.cube)) ? 1 : levels, faces = k.cube ? 6 : 1, layers = (k.array ? L : 1);
            MTLTextureDescriptor *td = [MTLTextureDescriptor new]; td.textureType = k.t; td.pixelFormat = k.depth ? MTLPixelFormatDepth32Float : MTLPixelFormatRGBA16Float; td.width = w; td.height = h; td.depth = d; td.mipmapLevelCount = m; td.arrayLength = layers;
            td.usage = MTLTextureUsageShaderRead | (k.depth ? MTLTextureUsageRenderTarget : 0); td.storageMode = MTLStorageModePrivate; id<MTLTexture> tex = [dev newTextureWithDescriptor:td];
            // Every texel gets four numbers of its own, the same on every machine.
            id<MTLCommandBuffer> up = [queue commandBuffer]; id<MTLBlitCommandEncoder> bl = [up blitCommandEncoder]; uint32_t seed = 77;
            for (uint32_t s = 0; s < layers * faces; ++s) for (uint32_t l = 0; l < m; ++l) {
                const uint32_t lw = MAX(w >> l, 1u), lh = MAX(h >> l, 1u), ld = MAX(d >> l, 1u), px = k.depth ? 4 : 8, row = (lw * px + 255) & ~255u; id<MTLBuffer> b = [dev newBufferWithLength:row * lh * ld options:0];
                for (uint32_t z = 0; z < ld; ++z) for (uint32_t y = 0; y < lh; ++y) for (uint32_t x = 0; x < lw; ++x) for (int c = 0; c < (k.depth ? 1 : 4); ++c) { seed = seed * 1664525u + 1013904223u; const float v = float(seed >> 20 & 255) / 256.0f; uint8_t *p = (uint8_t *)b.contents + (z * lh + y) * row + x * px;
                    if (k.depth) memcpy(p, &v, 4); else { const __fp16 q = v; memcpy(p + c * 2, &q, 2); } }
                [bl copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * lh sourceSize:MTLSizeMake(lw, lh, ld) toTexture:tex destinationSlice:s destinationLevel:l destinationOrigin:MTLOriginMake(0, 0, 0)]; }
            [bl endEncoding]; [up commit]; [up waitUntilCompleted]; if (up.error) { printf("%s: no texture: %s\n", k.name, up.error.localizedDescription.UTF8String); continue; }

            const char *pos = k.dims == 1 ? "c.x" : k.dims == 2 ? "c.xy" : "c.xyz", *layer = k.array ? ", uint(a.layer)" : "", *off = k.dims == 1 ? "int(a.off.x)" : k.dims == 2 ? "a.off.xy" : "a.off.xyz"; const bool one = k.dims == 1, offs = !k.cube && !one, gathers = k.dims == 2 || k.cube; std::string body;
            auto add = [&](int op, const std::string &expr) { body += "  case " + std::to_string(op) + ": r = " + (k.depth ? "float4(" + expr + ")" : expr) + "; break;\n"; }; const std::string at = std::string("t.sample(s, ") + pos + layer;
            const char *grad = k.cube ? "gradientcube(a.dx.xyz, a.dy.xyz)" : k.dims == 3 ? "gradient3d(a.dx.xyz, a.dy.xyz)" : "gradient2d(a.dx.xy, a.dy.xy)";
            add(0, at + ")"); if (!one) { add(1, at + ", level(a.lod))"); add(2, at + ", " + grad + ")"); add(3, at + ", " + grad + ", min_lod_clamp(a.lod))"); }
            if (offs) add(4, at + ", level(a.lod), int" + (k.dims == 2 ? "2" : "3") + "(" + off + "))");
            if (gathers) for (int c = 0; c < (k.depth ? 1 : 4); ++c) { const std::string comp = k.depth ? "" : std::string(", component::") + "xyzw"[c]; body += "  case " + std::to_string(5 + c) + ": r = t.gather(s, " + pos + layer + (k.cube ? "" : ", int2(0)") + comp + "); break;\n"; if (!k.cube) body += "  case " + std::to_string(9 + c) + ": r = t.gather(s, " + pos + layer + ", a.off.xy" + comp + "); break;\n"; }
            // Reading by place: inside, and outside of it (Metal says 0 comes back there).
            const std::string rd = one ? "uint(a.at.x)" : k.dims == 2 || k.cube ? "uint2(a.at.xy)" : "uint3(a.at.xyz)"; add(13, "t.read(" + rd + (k.cube ? ", uint(a.at.z) % 6" : "") + (k.array ? ", uint(a.layer)" : "") + (one ? "" : ", uint(a.lod)") + ")");
            body += std::string("  case 14: { uint l = uint(a.lod); (void)l; r = float4(t.get_width(") + (one ? "" : "l") + "), " + (one ? "0" : "t.get_height(l)") + ", " + (d > 1 ? "t.get_depth(l)" : k.array ? "t.get_array_size()" : "0") + ", " + (one ? "1" : "t.get_num_mip_levels()") + "); break; }\n";
            if (k.depth) { body += std::string("  case 15: r = t.sample_compare(q, ") + pos + layer + ", a.ref, level(0)); break;\n  case 16: r = t.gather_compare(q, " + pos + layer + ", a.ref); break;\n"; if (!k.cube) body += std::string("  case 17: r = t.sample_compare(q, ") + pos + layer + ", a.ref, level(0), a.off.xy); break;\n"; }
            NSString *src = [NSString stringWithFormat:@"#pragma clang diagnostic ignored \"-Wunused-variable\"\n#include <metal_stdlib>\nusing namespace metal;\nstruct A { float4 c, dx, dy; int4 off; float lod, layer, ref, bias; int4 at; };\n"
                "kernel void look(%s t [[texture(0)]], sampler s [[sampler(0)]], sampler q [[sampler(1)]], const device A *as [[buffer(0)]], constant uint &op [[buffer(1)]], device float4 *o [[buffer(2)]], uint i [[thread_position_in_grid]]) {\n  A a = as[i]; float4 c = a.c; float4 r = -1; switch (op) {\n%s  } o[i] = r; }\n"
                "struct V { float4 p [[position]]; float2 u; };\nvertex V corners(uint i [[vertex_id]]) { float2 u = float2(i & 1, i >> 1); return {float4(u * 2 - 1, 0, 1), u}; }\n"
                "struct F { float scale, bias, floor; uint op; };\nfragment float4 pic(V v [[stage_in]], %s t [[texture(0)]], sampler s [[sampler(0)]], constant F &f [[buffer(0)]]) { float2 u = v.u * f.scale; float4 c = %s; struct { float layer; int4 off; } a = {1, 0}; float4 r = 0; switch (f.op) {\n"
                "  case 0: r = %s); break;\n%s  } return r; }\n", k.type, body.c_str(), k.type, k.cube ? "float4(normalize(float3(u - 0.4, 0.7 - u.x)), 0)" : "float4(u, 0.3 + u.x * 0.5, 0)",
                (k.depth ? "float4(" + at + ")" : at).c_str(), one ? "" : ((std::string("  case 1: r = ") + (k.depth ? "float4(" : "") + at + ", bias(f.bias)" + (k.depth ? ")" : "") + "); break;\n  case 2: r = " + (k.depth ? "float4(" : "") + at + ", min_lod_clamp(f.floor)" + (k.depth ? ")" : "") + "); break;\n  case 3: r = float4(t.calculate_clamped_lod(s, " + pos + "), t.calculate_unclamped_lod(s, " + pos + "), 0, 0); break;\n").c_str())];
            NSError *err = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&err]; if (!lib) { printf("%s: %.900s\n", k.name, err.localizedDescription.UTF8String); return 1; }
            id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"look"] error:&err]; MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [lib newFunctionWithName:@"corners"]; pd.fragmentFunction = [lib newFunctionWithName:@"pic"]; pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
            id<MTLRenderPipelineState> rp = [dev newRenderPipelineStateWithDescriptor:pd error:&err]; if (!p || !rp) { printf("%s: refused: %s\n", k.name, err.localizedDescription.UTF8String); ++refused; continue; }

            struct A { float c[4], dx[4], dy[4]; int32_t off[4]; float lod, layer, ref, bias; int32_t at[4]; }; id<MTLBuffer> in = [dev newBufferWithLength:N * sizeof(A) options:0], out = [dev newBufferWithLength:N * 16 options:0]; A *a = (A *)in.contents;
            auto rnd = [&] { seed = seed * 1664525u + 1013904223u; return float(seed >> 12) / 1048576.0f; };
            for (uint32_t i = 0; i < N; ++i) { A &x = a[i]; for (int c = 0; c < 4; ++c) { x.c[c] = k.cube ? rnd() * 2 - 1 : i < N / 2 ? rnd() : rnd() * 5 - 2; x.dx[c] = (rnd() - 0.5f) * 0.4f; x.dy[c] = (rnd() - 0.5f) * 0.4f; x.off[c] = int(rnd() * 16) - 8; x.at[c] = int(rnd() * (i % 4 ? 8 : 24)); }
                // Each gradient along one side of the texture: with two slanting ones an Apple chip goes by the longer, ours by the longest axis of the ellipse they make.
                if (!k.cube) for (int c = 0; c < 3; ++c) { if (c != int(i % k.dims)) x.dx[c] = 0; if (c != int((i + 1) % k.dims)) x.dy[c] = 0; }
                x.lod = i % 3 == 0 ? 0 : i % 3 == 1 ? float(int(rnd() * 5)) : rnd() * 5 - 0.5f; x.layer = float(int(rnd() * (L + 1))); x.ref = float(int(rnd() * 256)) / 256.0f; }
            { Case c; c.name = std::string(k.name) + ": places"; for (uint32_t i = 0; i < N; ++i) c.v.insert(c.v.end(), {a[i].c[0], a[i].c[1], a[i].c[2], a[i].lod + 10 * a[i].layer}); all.push_back(c); }
            struct Rule { std::string name; MTLSamplerDescriptor *d; int ops; }; std::vector<Rule> rules;   // ops: 0 all of them, 1 the plain ones
            const char *edges[] = {"edge", "mirror once", "repeat", "mirror", "zero", "border"}; const char *borders[] = {"clear", "black", "white"};
            for (int e = 0; e < 6; ++e) for (int b = 0; b < (e == 5 ? 3 : 1); ++b) for (int f = 0; f < 2; ++f) for (int mip = 0; mip < 3; ++mip) {
                if (k.cube && e != 0 && e != 2) continue; if (one && mip) continue;
                MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.sAddressMode = MTLSamplerAddressMode(e); sd.tAddressMode = MTLSamplerAddressMode(k.cube ? e : e == 5 ? 5 : (e + 1) % 5); sd.rAddressMode = MTLSamplerAddressMode(e); sd.borderColor = MTLSamplerBorderColor(b);
                sd.minFilter = sd.magFilter = MTLSamplerMinMagFilter(f); sd.mipFilter = MTLSamplerMipFilter(mip); rules.push_back({std::string(edges[e]) + (e == 5 ? std::string(" ") + borders[b] : "") + (f ? ", linear" : ", nearest") + (mip == 1 ? ", nearest level" : mip ? ", between levels" : ""), sd, 0}); }
            { MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.magFilter = MTLSamplerMinMagFilterLinear; sd.mipFilter = MTLSamplerMipFilterNearest; rules.push_back({"near linear, far nearest", sd, 1}); sd = [sd copy]; sd.magFilter = MTLSamplerMinMagFilterNearest; sd.minFilter = MTLSamplerMinMagFilterLinear; rules.push_back({"near nearest, far linear", sd, 1});
              sd = [sd copy]; sd.mipFilter = MTLSamplerMipFilterLinear; sd.lodMinClamp = 0.75; sd.lodMaxClamp = 1.5; rules.push_back({"levels 0.75 to 1.5", sd, 1}); }
            if (k.dims == 2 && !k.array) for (int f = 0; f < 2; ++f) for (int e : {0, 4, 5}) { MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.normalizedCoordinates = NO; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilter(f); sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressMode(e); rules.push_back({std::string("in texels, ") + edges[e] + (f ? ", linear" : ", nearest"), sd, 2}); }
            for (const Rule &r : rules) for (int op = 0; op < 15; ++op) {
                if (body.find("case " + std::to_string(op) + ":") == std::string::npos || (r.ops == 1 && op > 3) || (r.ops == 2 && op != 0) || ((op == 13 || op == 14) && &r != &rules[0])) continue;
                const char *opn[] = {"plain", "level", "gradient", "gradient, floor", "level, offset", "gather x", "gather y", "gather z", "gather w", "gather x, offset", "gather y, offset", "gather z, offset", "gather w, offset", "read", "sizes"}; const std::string name = std::string(k.name) + ": " + opn[op] + ((op == 13 || op == 14) ? "" : ": " + r.name);
                if (!strstr(name.c_str(), only)) continue; id<MTLSamplerState> s = [dev newSamplerStateWithDescriptor:r.d]; id<MTLBuffer> use = in;
                if (r.ops == 2) { use = [dev newBufferWithBytes:in.contents length:in.length options:0]; A *q = (A *)use.contents; for (uint32_t i = 0; i < N; ++i) { q[i].c[0] *= w; q[i].c[1] *= h; } }
                id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; const uint32_t o = op; [e setComputePipelineState:p]; [e setTexture:tex atIndex:0]; [e setSamplerState:s atIndex:0]; [e setSamplerState:s atIndex:1]; [e setBuffer:use offset:0 atIndex:0]; [e setBytes:&o length:4 atIndex:1]; [e setBuffer:out offset:0 atIndex:2];
                [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; Case c; c.name = name; c.v.assign((float *)out.contents, (float *)out.contents + N * 4); if (cb.error) { printf("%s: %s\n", name.c_str(), cb.error.localizedDescription.UTF8String); c.v[0] = -12345; } all.push_back(c); }
            const char *cmps[] = {"never", "less", "equal", "lessequal", "greater", "notequal", "greaterequal", "always"};
            if (k.depth) for (int cmp = 0; cmp < 8; ++cmp) for (int f = 0; f < 2; ++f) for (int ed : {0, 2, 5}) for (int op = 15; op < 18; ++op) {
                if ((k.cube && (op == 17 || ed == 5))) continue; const char *opn[] = {"compare", "gather compare", "compare, offset"}; const std::string name = std::string(k.name) + ": " + opn[op - 15] + " " + cmps[cmp] + (f ? ", linear, " : ", nearest, ") + edges[ed]; if (!strstr(name.c_str(), only)) continue;
                MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.compareFunction = MTLCompareFunction(cmp); sd.minFilter = sd.magFilter = MTLSamplerMinMagFilter(f); sd.sAddressMode = sd.tAddressMode = sd.rAddressMode = MTLSamplerAddressMode(ed); sd.borderColor = MTLSamplerBorderColorOpaqueWhite; id<MTLSamplerState> s = [dev newSamplerStateWithDescriptor:sd];
                id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; const uint32_t o = op; [e setComputePipelineState:p]; [e setTexture:tex atIndex:0]; [e setSamplerState:s atIndex:0]; [e setSamplerState:s atIndex:1]; [e setBuffer:in offset:0 atIndex:0]; [e setBytes:&o length:4 atIndex:1]; [e setBuffer:out offset:0 atIndex:2];
                [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; Case c; c.name = name; c.v.assign((float *)out.contents, (float *)out.contents + N * 4); all.push_back(c); }
            // In a picture the chip works out the level itself.
            for (int op = 0; op < (one ? 1 : 4); ++op) for (const float scale : {0.5f, 2.0f, 3.7f, 9.0f}) for (int mip = 0; mip < (one ? 1 : 3); ++mip) for (int an : {1, 4}) for (int f = 0; f < 2; ++f) {
                if (an > 1 && (one || !f || k.depth)) continue; char num[32]; snprintf(num, sizeof num, "%g", scale); const char *opn[] = {"picture", "picture, bias", "picture, floor", "picture, its level"}; const std::string name = std::string(k.name) + ": " + opn[op] + " x" + num + (f ? ", linear" : ", nearest") + (mip == 1 ? ", nearest level" : mip ? ", between levels" : "") + (an > 1 ? ", 4 along" : ""); if (!strstr(name.c_str(), only)) continue;
                MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new]; sd.minFilter = sd.magFilter = MTLSamplerMinMagFilter(f); sd.mipFilter = MTLSamplerMipFilter(mip); sd.sAddressMode = sd.tAddressMode = MTLSamplerAddressModeRepeat; sd.maxAnisotropy = an; id<MTLSamplerState> s = [dev newSamplerStateWithDescriptor:sd];
                MTLTextureDescriptor *cd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:32 height:32 mipmapped:NO]; cd.usage = MTLTextureUsageRenderTarget; cd.storageMode = MTLStorageModePrivate; id<MTLTexture> c = [dev newTextureWithDescriptor:cd];
                MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor]; pass.colorAttachments[0].texture = c; pass.colorAttachments[0].loadAction = MTLLoadActionClear; pass.colorAttachments[0].storeAction = MTLStoreActionStore; struct { float scale, bias, floor; uint32_t op; } fa = {scale, 1.25f, 1.5f, uint32_t(op)}; id<MTLBuffer> back = [dev newBufferWithLength:32 * 32 * 16 options:0];
                id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:pass]; [e setRenderPipelineState:rp]; [e setFragmentTexture:tex atIndex:0]; [e setFragmentSamplerState:s atIndex:0]; [e setFragmentBytes:&fa length:sizeof fa atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4]; [e endEncoding];
                id<MTLBlitCommandEncoder> b = [cb blitCommandEncoder]; [b copyFromTexture:c sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(32, 32, 1) toBuffer:back destinationOffset:0 destinationBytesPerRow:512 destinationBytesPerImage:16384]; [b endEncoding]; [cb commit]; [cb waitUntilCompleted];
                Case r; r.name = name; r.v.assign((float *)back.contents, (float *)back.contents + N * 4); if (cb.error) r.v[0] = -12345; all.push_back(r); }
        }
        const bool good = save(argv[1], all); printf("%s: %zu cases, %d refused%s\n", dev.name.UTF8String, all.size(), refused, good ? "" : ", NOT SAVED"); return !good;
    }
}

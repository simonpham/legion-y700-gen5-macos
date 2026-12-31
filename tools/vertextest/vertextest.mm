// tools/vertextest: does a vertex program get the numbers Metal promises, for every vertex format? 256 vertices of random bits each, at an odd offset and with a
// stride that is not the format's size; missing channels have to be 0, 0, 1. The processor works out what must come. Runs on any Mac.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Metal -framework Foundation vertextest.mm -o vertextest
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

struct Fmt { const char *name; MTLVertexFormat f; int n, bits; char type; bool norm; };   // type: u, i, f; special ones: a = 10 10 10 2, b = 11 11 10 float, e = 9 9 9 5; swap: b g r a
static float halfToFloat(uint16_t h) { const int e = h >> 10 & 31, m = h & 1023; const float v = e == 31 ? (m ? NAN : INFINITY) : e ? ldexpf(1024 + m, e - 25) : ldexpf(m, -24); return h & 0x8000 ? -v : v; }
static float small(uint32_t v, int mant) { const int e = v >> mant & 31, m = v & ((1 << mant) - 1); return e == 31 ? (m ? NAN : INFINITY) : e ? ldexpf((1 << mant) + m, e - 15 - mant) : ldexpf(m, -14 - mant); }

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *only = argc > 1 ? argv[1] : ""; id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> queue = [dev newCommandQueue];
#define V(n, c, b, t, nr) {#n, MTLVertexFormat##n, c, b, t, nr}
        const Fmt formats[] = {
            V(UChar, 1, 8, 'u', 0), V(UChar2, 2, 8, 'u', 0), V(UChar3, 3, 8, 'u', 0), V(UChar4, 4, 8, 'u', 0), V(Char, 1, 8, 'i', 0), V(Char2, 2, 8, 'i', 0), V(Char3, 3, 8, 'i', 0), V(Char4, 4, 8, 'i', 0),
            V(UCharNormalized, 1, 8, 'u', 1), V(UChar2Normalized, 2, 8, 'u', 1), V(UChar3Normalized, 3, 8, 'u', 1), V(UChar4Normalized, 4, 8, 'u', 1), V(UChar4Normalized_BGRA, 4, 8, 's', 1),
            V(CharNormalized, 1, 8, 'i', 1), V(Char2Normalized, 2, 8, 'i', 1), V(Char3Normalized, 3, 8, 'i', 1), V(Char4Normalized, 4, 8, 'i', 1),
            V(UShort, 1, 16, 'u', 0), V(UShort2, 2, 16, 'u', 0), V(UShort3, 3, 16, 'u', 0), V(UShort4, 4, 16, 'u', 0), V(Short, 1, 16, 'i', 0), V(Short2, 2, 16, 'i', 0), V(Short3, 3, 16, 'i', 0), V(Short4, 4, 16, 'i', 0),
            V(UShortNormalized, 1, 16, 'u', 1), V(UShort2Normalized, 2, 16, 'u', 1), V(UShort3Normalized, 3, 16, 'u', 1), V(UShort4Normalized, 4, 16, 'u', 1),
            V(ShortNormalized, 1, 16, 'i', 1), V(Short2Normalized, 2, 16, 'i', 1), V(Short3Normalized, 3, 16, 'i', 1), V(Short4Normalized, 4, 16, 'i', 1),
            V(Half, 1, 16, 'f', 0), V(Half2, 2, 16, 'f', 0), V(Half3, 3, 16, 'f', 0), V(Half4, 4, 16, 'f', 0), V(Float, 1, 32, 'f', 0), V(Float2, 2, 32, 'f', 0), V(Float3, 3, 32, 'f', 0), V(Float4, 4, 32, 'f', 0),
            V(UInt, 1, 32, 'u', 0), V(UInt2, 2, 32, 'u', 0), V(UInt3, 3, 32, 'u', 0), V(UInt4, 4, 32, 'u', 0), V(Int, 1, 32, 'i', 0), V(Int2, 2, 32, 'i', 0), V(Int3, 3, 32, 'i', 0), V(Int4, 4, 32, 'i', 0),
            V(UInt1010102Normalized, 4, 0, 'a', 1), V(Int1010102Normalized, 4, 0, 'A', 1), V(FloatRG11B10, 3, 0, 'b', 0), V(FloatRGB9E5, 3, 0, 'e', 0),
        };
        const uint32_t N = 256; int bad = 0, seen = 0, refused = 0;
        for (const Fmt &f : formats) for (int small4 = 0; small4 < 2; ++small4) {   // small4: the program asks for fewer channels than the format has, or for all four
            if (!strstr(f.name, only)) continue;
            const bool whole = (f.type == 'u' || f.type == 'i') && !f.norm; const int want = small4 ? 1 : 4; const char *t = whole ? (f.type == 'u' ? "uint" : "int") : "float";
            NSString *type = want == 1 ? @(t) : [NSString stringWithFormat:@"%s4", t];
            NSString *src = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nstruct In { %@ a [[attribute(3)]]; };\n"
                "vertex void v(In in [[stage_in]], device uint4 *out [[buffer(1)]], uint i [[vertex_id]]) { %s4 x = %s4(0); x%@ = in.a; out[i] = as_type<uint4>(x); }", type, t, t, want == 1 ? @".x" : @""];
            NSError *err = nil; id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&err]; if (!lib) { printf("no program: %s\n", err.localizedDescription.UTF8String); return 1; }
            const uint32_t size = f.bits ? f.n * f.bits / 8 : 4, stride = (size + 3) / 4 * 4 + 8, offset = 4;
            MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor]; vd.attributes[3].format = f.f; vd.attributes[3].offset = offset; vd.attributes[3].bufferIndex = 0; vd.layouts[0].stride = stride;
            MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new]; pd.vertexFunction = [lib newFunctionWithName:@"v"]; pd.vertexDescriptor = vd; pd.rasterizationEnabled = NO; pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
            id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:pd error:&err]; if (!p) { ++refused; printf("refused: %-24s %.140s\n", f.name, err.localizedDescription.UTF8String); continue; }
            id<MTLBuffer> in = [dev newBufferWithLength:N * stride + 64 options:0], out = [dev newBufferWithLength:N * 16 options:0]; uint8_t *b = (uint8_t *)in.contents; uint64_t s = 5;
            for (uint32_t i = 0; i < in.length; ++i) { s = s * 6364136223846793005ull + 1442695040888963407ull; b[i] = uint8_t(s >> 40); }
            for (uint32_t i = 0; i < 8 * size; ++i) b[offset + (i / size) * stride + i % size] = (i / size) & 1 ? 0x80 : (i / size) & 2 ? 0xff : (i / size) & 4 ? 0x7f : 0;   // the ends of the range
            id<MTLTexture> tex = [dev newTextureWithDescriptor:({ MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO]; d.usage = MTLTextureUsageRenderTarget; d; })];
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor]; rp.colorAttachments[0].texture = tex; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp]; [e setRenderPipelineState:p]; [e setVertexBuffer:in offset:0 atIndex:0]; [e setVertexBuffer:out offset:0 atIndex:1];
            [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:N]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; ++seen;
            if (cb.error) { ++bad; printf("WRONG %-24s the job failed: %s\n", f.name, cb.error.localizedDescription.UTF8String); continue; }
            uint32_t wrong = 0, first = 0, fc = 0; double got = 0, must = 0; const uint32_t *o = (const uint32_t *)out.contents;
            for (uint32_t i = 0; i < N; ++i) {
                const uint8_t *q = b + offset + i * stride; double w[4] = {0, 0, 0, 1}; uint32_t d; memcpy(&d, q, 4);
                for (int c = 0; c < f.n && f.bits; ++c) {
                    uint32_t raw = 0; memcpy(&raw, q + c * f.bits / 8, f.bits / 8); const int sh = 32 - f.bits; const double top = f.bits == 32 ? 4294967295.0 : (1u << f.bits) - 1;
                    if (f.type == 'f') { float x; if (f.bits == 32) memcpy(&x, &raw, 4); else x = halfToFloat(uint16_t(raw)); w[c] = x; }
                    else if (f.type == 'i') { const int32_t v = int32_t(raw << sh) >> sh; w[c] = f.norm ? std::max(v / double((1u << (f.bits - 1)) - 1), -1.0) : v; }
                    else w[c] = f.norm ? raw / top : raw;
                }
                if (f.type == 's') std::swap(w[0], w[2]);
                if (f.type == 'a') { w[0] = (d & 1023) / 1023.0; w[1] = (d >> 10 & 1023) / 1023.0; w[2] = (d >> 20 & 1023) / 1023.0; w[3] = (d >> 30) / 3.0; }
                if (f.type == 'A') { for (int c = 0; c < 3; ++c) w[c] = std::max((int32_t(d << (22 - 10 * c)) >> 22) / 511.0, -1.0); w[3] = std::max(double(int32_t(d) >> 30), -1.0); }
                if (f.type == 'b') { w[0] = small(d & 2047, 6); w[1] = small(d >> 11 & 2047, 6); w[2] = small(d >> 22, 5); }
                if (f.type == 'e') for (int c = 0; c < 3; ++c) w[c] = ldexp(double(d >> (9 * c) & 511), int(d >> 27) - 24);
                for (int c = 0; c < want; ++c) {
                    double g; if (whole) g = f.type == 'u' ? double(o[i * 4 + c]) : double(int32_t(o[i * 4 + c])); else { float x; memcpy(&x, &o[i * 4 + c], 4); g = x; }
                    const bool ok = std::isnan(w[c]) ? std::isnan(g) : whole ? g == w[c] : fabs(g - w[c]) <= fabs(w[c]) * 3e-7 || (fabs(w[c]) < 1.2e-38 && fabs(g) < 1.2e-38) || g == w[c];
                    if (!ok && !wrong++) first = i, fc = c, got = g, must = w[c];
                }
            }
            if (wrong) { ++bad; printf("WRONG %-24s %s: %u of %u numbers, vertex %u channel %u is %.9g, not %.9g\n", f.name, want == 4 ? "four asked" : "one asked", wrong, N * want, first, fc, got, must); }
        }
        printf("%s: %d runs, %d wrong, %d refused\n", dev.name.UTF8String, seen, bad, refused); return bad != 0;
    }
}

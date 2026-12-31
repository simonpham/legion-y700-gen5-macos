// tools/filtertest: every built-in Core Image filter on the graphics chip, to compare with another Mac's.
//   clang++ -std=c++20 -O1 -fobjc-arc -framework Foundation -framework Metal -framework CoreImage -framework CoreGraphics filtertest.mm -o filtertest
//   filtertest OUT [NAMEPART]                 run them, write the pictures (128 x 128, halves) into OUT
//   filtertest compare A B [TOLERANCE]        which filters differ, by how much, and in how many numbers
#import <CoreImage/CoreImage.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <vector>

constexpr int S = 128;
static std::map<std::string, std::vector<float>> load(const char *path) {
    std::map<std::string, std::vector<float>> r; NSData *d = [NSData dataWithContentsOfFile:@(path)]; const uint8_t *p = (const uint8_t *)d.bytes, *end = p + d.length;
    while (p < end) { uint32_t n; memcpy(&n, p, 4); std::string k((const char *)p + 4, n); p += 4 + n; std::vector<float> v(S * S * 4); for (auto &x : v) { __fp16 h; memcpy(&h, p, 2); p += 2; x = h; } r[k] = v; } return r;
}
// A picture with edges, a smooth part, fine noise and a transparent corner; another one for filters that take two.
static CIImage *picture(int which) {
    const int W = 320; NSMutableData *d = [NSMutableData dataWithLength:W * W * 4]; uint8_t *p = (uint8_t *)d.mutableBytes; uint32_t s = 7 + which;
    for (int y = 0; y < W; ++y) for (int x = 0; x < W; ++x, p += 4) { s = s * 1664525u + 1013904223u; const int noise = s >> 27; float r = x * 255.0f / W, g = y * 255.0f / W, b = ((x / 20 + y / 20) & 1) ? 220 : 40; if (which) { std::swap(r, b); g = 255 - g; }
        const float dx = x - 150, dy = y - 170, in = dx * dx + dy * dy < 60 * 60; if (in) { r = 230; g = which ? 40 : 180; b = 90; } const float a = x + y < 60 ? 0.5f : 1.0f; p[0] = uint8_t(std::min(255.0f, r * a + noise * a / 2)); p[1] = uint8_t(std::min(255.0f, g * a)); p[2] = uint8_t(std::min(255.0f, b * a)); p[3] = uint8_t(255 * a); for (int c = 0; c < 3; ++c) p[c] = std::min(p[c], p[3]); }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CIImage *i = [CIImage imageWithBitmapData:d bytesPerRow:W * 4 size:CGSizeMake(W, W) format:kCIFormatRGBA8 colorSpace:cs]; CGColorSpaceRelease(cs); return i;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 3 && !strcmp(argv[1], "compare")) {
            auto a = load(argv[2]), b = load(argv[3]); const float tol = argc > 4 ? atof(argv[4]) : 0.02f; int bad = 0, both = 0;
            for (auto &[k, v] : a) { if (!b.count(k)) { printf("%-44s only in the first\n", k.c_str()); continue; } ++both; int n = 0, at = -1; float most = 0; for (size_t i = 0; i < v.size(); ++i) { const float x = v[i], y = b[k][i]; const bool same = x == y || (std::isnan(x) && std::isnan(y)); const float off = same ? 0 : std::isfinite(x) && std::isfinite(y) ? fabsf(x - y) / std::max(1.0f, fabsf(x)) : 99; if (off > tol) { if (at < 0) at = int(i); ++n; } most = std::max(most, off); } if (n) { ++bad; printf("%-44s %5d of %d numbers differ, most %.3f; at %d,%d.%d %.4g | %.4g\n", k.c_str(), n, S * S * 4, most, at / 4 % S, at / 4 / S, at % 4, v[at], b[k][at]); } }
            for (auto &[k, v] : b) if (!a.count(k)) printf("%-44s only in the second\n", k.c_str());
            printf("%d of %d filters differ\n", bad, both); return bad != 0;
        }
        if (argc < 2) { printf("filtertest OUT [NAMEPART] | compare A B [TOLERANCE]\n"); return 1; }
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); NSDictionary *how = @{kCIContextCacheIntermediates: @NO, kCIContextWorkingFormat: @(kCIFormatRGBAh)}; CIContext *ctx = [CIContext contextWithMTLDevice:dev options:how]; CIImage *one = picture(0), *two = picture(1); CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
        FILE *f = fopen(argv[1], "wb"); int done = 0, none = 0; NSData *cube; { NSMutableData *c = [NSMutableData dataWithLength:8 * 8 * 8 * 16]; float *q = (float *)c.mutableBytes; for (int b = 0; b < 8; ++b) for (int g = 0; g < 8; ++g) for (int r = 0; r < 8; ++r, q += 4) { q[0] = b / 7.0f; q[1] = r / 7.0f; q[2] = 1 - g / 7.0f; q[3] = 1; } cube = c; }
        for (NSString *name in [[CIFilter filterNamesInCategory:kCICategoryBuiltIn] sortedArrayUsingSelector:@selector(compare:)]) { @autoreleasepool {
            if (argc > 2 && ![name containsString:@(argv[2])]) continue; CIFilter *fl = [CIFilter filterWithName:name]; [fl setDefaults]; int pics = 0;
            for (NSString *key in fl.inputKeys) { NSDictionary *at = fl.attributes[key]; NSString *cls = [at isKindOfClass:NSDictionary.class] ? at[kCIAttributeClass] : nil; if ([cls isEqual:@"CIImage"]) [fl setValue:pics++ ? two : one forKey:key]; else if ([key isEqual:@"inputCubeData"]) { [fl setValue:cube forKey:key]; [fl setValue:@8 forKey:@"inputCubeDimension"]; } else if ([key isEqual:@"inputMessage"]) [fl setValue:[@"a picture code" dataUsingEncoding:NSASCIIStringEncoding] forKey:key]; else if ([key isEqual:@"inputText"]) [fl setValue:[cls isEqual:@"NSAttributedString"] ? (id)[[NSAttributedString alloc] initWithString:@"Text 123"] : @"Text 123" forKey:key]; }
            CIImage *o = nil; @try { o = fl.outputImage; } @catch (NSException *e) { o = nil; } if (!o) { ++none; printf("no picture: %s\n", name.UTF8String); continue; }
            CGRect box = CGRectMake(96, 96, S, S), ex = o.extent; if (!CGRectIsInfinite(ex) && !CGRectContainsRect(ex, box)) box.origin = CGPointMake(floor(std::max(ex.origin.x, std::min(96.0, CGRectGetMidX(ex) - S / 2.0))), floor(std::max(ex.origin.y, std::min(96.0, CGRectGetMidY(ex) - S / 2.0))));
            std::vector<__fp16> px(S * S * 4); [ctx render:o toBitmap:px.data() rowBytes:S * 8 bounds:box format:kCIFormatRGBAh colorSpace:cs]; const std::string k = name.UTF8String; const uint32_t n = uint32_t(k.size()); fwrite(&n, 4, 1, f); fwrite(k.data(), 1, n, f); fwrite(px.data(), 2, px.size(), f); fflush(f); ++done; } }
        fclose(f); CGColorSpaceRelease(cs); printf("%s: %d filters, %d without a picture\n", dev.name.UTF8String, done, none); return 0;
    }
}

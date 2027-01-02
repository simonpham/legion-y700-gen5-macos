// How long a program waits for a shader from source, with the options that programs use: the first and the third one of a kind. ./compiletimes
// Each source is new (a number in it), so no finished library is taken from a cache; what may be shared is the prepared <metal_stdlib>.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); printf("%s, ms for a small shader from source: first, second, third\n", dev.name.UTF8String);
    struct { const char *name; NSUInteger version; int math, invariant, macros; } kinds[] = {
        {"as it comes", 0, -1, 0, 0}, {"Metal 2.1", MTLLanguageVersion2_1, -1, 0, 0}, {"Metal 2.4", MTLLanguageVersion2_4, -1, 0, 0}, {"Metal 3.0", MTLLanguageVersion3_0, -1, 0, 0},
        {"Metal 3.2", MTLLanguageVersion3_2, -1, 0, 0}, {"Metal 4.0", MTLLanguageVersion4_0, -1, 0, 0}, {"strict math", 0, MTLMathModeSafe, 0, 0},
        {"invariant", 0, -1, 1, 0}, {"with macros", 0, -1, 0, 1}, {"2.4, strict, invariant", MTLLanguageVersion2_4, MTLMathModeSafe, 1, 0}, {"3.1, invariant, macros", MTLLanguageVersion3_1, -1, 1, 1}};
    srandomdev(); const unsigned run = (unsigned)random();
    for (auto &k : kinds) {
        printf("  %-24s", k.name);
        for (int n = 0; n < 3; ++n) {
            MTLCompileOptions *o = [MTLCompileOptions new]; if (k.version) o.languageVersion = (MTLLanguageVersion)k.version; if (k.math >= 0) o.mathMode = (MTLMathMode)k.math; o.preserveInvariance = k.invariant;
            if (k.macros) o.preprocessorMacros = @{@"SIZE": @"4", @"QUALITY": @"2"};
            NSString *s = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void f(device float *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { o[i] = sin(float(i)) * %u.0f; }\n", run % 100000 + n];
            NSError *e = nil; const double t = CFAbsoluteTimeGetCurrent(); id<MTLLibrary> l = [dev newLibraryWithSource:s options:o error:&e];
            printf(" %8.1f%s", (CFAbsoluteTimeGetCurrent() - t) * 1e3, l ? "" : " FAILED");
        }
        printf("\n");
    }
    return 0; } }

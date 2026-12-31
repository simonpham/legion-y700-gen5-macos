// SPDX-License-Identifier: MIT
// debugging IN.metal OUT.metallib [plain]: Metal compiles IN with debugging on (line numbers in every function), the library goes to OUT, and the kernel must count right.
// debugging IN.metallib: the same with a finished library, as programs ship them. On the tablet only this shows the reader: our driver compiles IN.metal without line numbers.
#import <Metal/Metal.h>
#import <objc/message.h>
static int fail(const char *what, NSError *e) { fprintf(stderr, "debugging: %s: %s\n", what, e.localizedDescription.UTF8String ?: "-"); return 1; }
int main(int c, char **v) { @autoreleasepool {
    const BOOL ready = c == 2 && [@(v[1]) hasSuffix:@".metallib"]; if (c < 3 && !ready) return 2;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil; MTLCompileOptions *o = [MTLCompileOptions new]; const SEL on = NSSelectorFromString(@"setDebuggingEnabled:");
    if (c == 3) { if (![o respondsToSelector:on]) return fail("no debugging switch", nil); ((void (*)(id, SEL, BOOL))objc_msgSend)(o, on, YES); }
    id<MTLLibrary> l = ready ? [d newLibraryWithURL:[NSURL fileURLWithPath:@(v[1])] error:&e]
                             : [d newLibraryWithSource:[NSString stringWithContentsOfFile:@(v[1]) encoding:NSUTF8StringEncoding error:nil] options:o error:&e];
    if (!l) return fail("compile", e);
    const SEL s = NSSelectorFromString(@"libraryDataContents"); id r = !ready && [l respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(l, s) : nil;
    if (r && ![r writeToFile:@(v[2]) atomically:YES]) return fail("write", nil);
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    p.vertexFunction = [l newFunctionWithName:@"sample_position"]; p.fragmentFunction = [l newFunctionWithName:@"sample_color"];
    if (![d newRenderPipelineStateWithDescriptor:p error:&e]) return fail("drawing pipeline", e);
    id<MTLComputePipelineState> k = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"weighted_pair"] error:&e]; if (!k) return fail("kernel", e);
    enum { N = 1000 }; id<MTLBuffer> b[3]; for (int i = 0; i < 3; ++i) b[i] = [d newBufferWithLength:N * 4 options:MTLResourceStorageModeShared];
    float *x = b[0].contents, *y = b[1].contents, *z = b[2].contents; for (int i = 0; i < N; ++i) { x[i] = i * 4; y[i] = 4000 - i * 8; z[i] = -1; }
    id<MTLCommandBuffer> w = [[d newCommandQueue] commandBuffer]; id<MTLComputeCommandEncoder> q = [w computeCommandEncoder]; [q setComputePipelineState:k];
    for (int i = 0; i < 3; ++i) [q setBuffer:b[i] offset:0 atIndex:i];
    [q dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(8, 1, 1)]; [q endEncoding]; [w commit]; [w waitUntilCompleted];
    int bad = 0; for (int i = 0; i < N; ++i) bad += z[i] != x[i] * 0.25f + y[i] * 0.75f;
    printf("debugging: %s, 3 shaders %s, kernel wrong in %d of %d\n", d.name.UTF8String, ready ? "from a finished library" : c == 3 ? "with line numbers" : "plain", bad, N); return bad != 0; } }

// storedptrs [FILE.metal]: pointers that a shader keeps for later, in local memory, in structs, across loops and in functions, from an argument buffer and
// from bound buffers, compared with the same worked out here. An address that got lost on the way was read as 0 (BACKLOG 212).
// xcrun clang++ -O1 -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal storedptrs.mm -o storedptrs
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
enum { N = 256, LEN = 16 };
static uint32_t A[LEN], B[LEN], C[LEN], D[LEN], E[LEN];   // A B C: in the argument buffer; D E: bound
typedef struct { uint32_t *p, *q, n; } Pair;
static uint32_t take(Pair s, uint32_t i, uint32_t k) { uint32_t r = 0, *w = s.p; for (uint32_t j = 0; j <= k; ++j) { if ((i + j) & 1u) w = s.q; r = r * 7u + w[j]; } return r; }
static uint32_t walk(uint32_t **list, uint32_t *p, uint32_t n, uint32_t i) { uint32_t r = 0; for (uint32_t k = 0; k < n; ++k) { r = r * 5u + p[k]; p = list[(r + i) % 3u]; } return r; }
static const char *names[] = {"args_array", "args_either", "bound_struct", "mixed", "mixed_array", "distance", "through_array", "copied", "textures", "one_bound", "one_args", "as_number"};
static uint32_t want(int t, uint32_t i) {
    uint32_t r = 0;
    switch (t) {
    case 0: { uint32_t *p[3] = {A, B, C}; for (uint32_t k = 0; k < 3; ++k) if ((i + k) % 5u != 4u) r = r * 1000u + p[(i + k) % 3u][k]; break; }
    case 1: { Pair s = (i & 1u) ? (Pair){A, B, i} : (Pair){B, C, i}; for (uint32_t k = 0; k < (i % 4u) + 1u; ++k) r += s.p[k] * 3u + s.q[k]; break; }
    case 2: { Pair s = {D, E, i}; r = take(s, i, i % 3u); if (r % 3u == 1u) { r += take(s, i + 1u, 2u); if (r % 5u == 2u) r ^= take(s, i, 1u); } break; }
    case 3: { uint32_t *p = (i & 1u) ? A : D; for (uint32_t k = 0; k < (i % 4u) + 1u; ++k) { r = r * 11u + p[k]; if (r & 1u) p = B; else if (r & 2u) p = D; } break; }
    case 4: { uint32_t *p[4] = {A, D, B, D + 2}; for (uint32_t k = 0; k < (i % 4u) + 1u; ++k) r = r * 13u + p[(i + k * r) & 3u][k]; break; }
    case 5: { uint32_t *p = (i & 1u) ? A + (i & 3u) : D + 1; for (uint32_t k = 0; k < i % 5u; ++k) { r = r * 3u + *p; p += 1; if ((r & 7u) == 5u) p = C + k; } r += *p; break; }
    case 6: { uint32_t *l[3] = {D, E, B}; r = walk(l, E, i % 6u, i) + walk(l, A, 2u + (i & 1u), i + 1u); break; }
    case 7: { Pair one = {D, A, 1}, two = {B, E, 2}, now = one; for (uint32_t k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now.p[k] + now.q[k] * now.n; if ((r >> 3) & 1u) now = two; else if ((r >> 4) & 1u) now = one; } break; }
    case 8: { Pair one = {D, E, 2}, two = {E, D, 2}, now = one; for (uint32_t k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now.p[k] + now.q[k] * 2u; if ((r >> 3) & 1u) now = two; else if ((r >> 4) & 1u) now = one; } break; }
    case 9: case 10: {
        uint32_t *l[2][3] = {{D, E, D + 3}, {A, B, C}}, **list = l[t - 9], *now = list[i % 3u];
        for (uint32_t k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now[k]; if ((r >> 3) & 1u) now = list[(i + k) % 3u]; } break; }
    case 11: { uint32_t *now = (i & 1u) ? D : B; for (uint32_t k = 0; k < (i % 5u) + 1u; ++k) { r = r * 17u + now[k]; if ((r >> 3) & 1u) now = E + 1; } break; }
    }
    return r;
}
int main(int argc, char **argv) { @autoreleasepool {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice(); NSError *e = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:[NSString stringWithContentsOfFile:@(argc > 1 ? argv[1] : "storedptrs.metal") encoding:NSUTF8StringEncoding error:nil] options:nil error:&e];
    if (!lib) { printf("no library: %s\n", e.localizedDescription.UTF8String); return 2; }
    uint32_t *all[] = {A, B, C, D, E}; id<MTLBuffer> b[5]; id<MTLTexture> t[2];
    // Every thread shows in the sums where it read: the numbers grow by another step in each buffer
    for (int j = 0; j < 5; ++j) { for (int k = 0; k < LEN; ++k) all[j][k] = 101u * (j + 1) + k * (2 * j + 3); b[j] = [dev newBufferWithBytes:all[j] length:LEN * 4 options:0]; }
    for (int j = 0; j < 2; ++j) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:LEN height:1 mipmapped:NO]; d.storageMode = MTLStorageModeShared;
        t[j] = [dev newTextureWithDescriptor:d]; [t[j] replaceRegion:MTLRegionMake2D(0, 0, LEN, 1) mipmapLevel:0 withBytes:all[3 + j] bytesPerRow:LEN * 4];
    }
    id<MTLBuffer> args = [dev newBufferWithLength:24 options:0]; for (int j = 0; j < 3; ++j) ((uint64_t *)args.contents)[j] = b[j].gpuAddress;
    id<MTLCommandQueue> q = [dev newCommandQueue]; int bad = 0; const int cases = sizeof names / sizeof *names;
    for (int c = 0; c < cases; ++c) {
        id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@(names[c])] error:&e];
        if (!p) { printf("%-14s no program: %s\n", names[c], e.localizedDescription.UTF8String); ++bad; continue; }
        id<MTLBuffer> out = [dev newBufferWithLength:N * 4 options:0]; id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
        [ce setComputePipelineState:p]; [ce setBuffer:args offset:0 atIndex:0]; [ce setBuffer:out offset:0 atIndex:1]; [ce setBuffer:b[3] offset:0 atIndex:2]; [ce setBuffer:b[4] offset:0 atIndex:3];
        [ce setTexture:t[0] atIndex:0]; [ce setTexture:t[1] atIndex:1];
        id<MTLResource> used[] = {b[0], b[1], b[2]}; [ce useResources:used count:3 usage:MTLResourceUsageRead];
        [ce dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)]; [ce endEncoding]; [cb commit]; [cb waitUntilCompleted];
        uint32_t *o = (uint32_t *)out.contents; int w = 0, first = -1; for (int i = 0; i < N; ++i) if (o[i] != want(c, i)) { if (first < 0) first = i; ++w; }
        if (cb.error) printf("%-14s stopped: %s\n", names[c], cb.error.localizedDescription.UTF8String);
        if (w) { printf("%-14s %d of %d wrong, first at %d: %u, not %u\n", names[c], w, N, first, o[first], want(c, first)); ++bad; } else printf("%-14s right\n", names[c]);
    }
    printf("%d of %d wrong\n", bad, cases); return bad != 0;
} }

// depthlevels: depth pictures with several levels, in every kind of memory. Each level gets its own value, once written by the processor (replaceRegion) and once cleared by a
// pass, and is read back by the processor (getBytes) and by the graphics chip (a copy into a buffer). The same text on Apple's driver and on ours means the same behaviour.
//   depthlevels > OUT; the output of Apple's driver lies next to this file (apple.txt)
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> queue;
static NSUInteger at(NSUInteger v, NSUInteger level) { return MAX(v >> level, 1); }
static float valueOf(NSUInteger level, NSUInteger x, NSUInteger y) { return (float)(level * 4 + (x & 1) + 2 * (y & 1) + 1) / 64; }
static void put(MTLPixelFormat f, void *p, float v) { if (f == MTLPixelFormatDepth16Unorm) *(uint16_t *)p = (uint16_t)(v * 65535 + 0.5f); else *(float *)p = v; }
static float get(MTLPixelFormat f, const void *p) { return f == MTLPixelFormatDepth16Unorm ? *(const uint16_t *)p / 65535.0f : *(const float *)p; }
// How many of a level's pixels hold what they should: "all", "none", or the count; "same" if the bytes were not touched
static void judge(MTLPixelFormat f, const unsigned char *p, NSUInteger pitch, NSUInteger w, NSUInteger h, NSUInteger bytes, NSUInteger level, bool cleared)
{
    NSUInteger good = 0, untouched = 0;
    for (NSUInteger y = 0; y < h; ++y) for (NSUInteger x = 0; x < w; ++x) {
        const unsigned char *q = p + y * pitch + x * bytes; bool none = true; for (NSUInteger i = 0; i < bytes; ++i) none = none && q[i] == 0x33;
        const float want = cleared ? (float)(level + 1) / 16 : valueOf(level, x, y), have = none ? 0 : get(f, q);
        untouched += none; good += !none && have > want - 0.0001f && have < want + 0.0001f;
    }
    if (untouched == w * h) printf(" same"); else if (good == w * h) printf(" all"); else if (!good) printf(" none"); else printf(" %lu/%lu", good, w * h);
}
static void look(id<MTLTexture> t, NSUInteger bytes, bool cleared)
{
    const MTLPixelFormat f = t.pixelFormat;
    if (t.storageMode != MTLStorageModePrivate) {
        printf(" | getBytes");
        for (NSUInteger l = 0; l < t.mipmapLevelCount; ++l) {
            const NSUInteger w = at(t.width, l), h = at(t.height, l), pitch = w * bytes; unsigned char *p = malloc(pitch * h); memset(p, 0x33, pitch * h);
            if (t.storageMode == MTLStorageModeManaged) { id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [b blitCommandEncoder]; [e synchronizeTexture:t slice:0 level:l]; [e endEncoding]; [b commit]; [b waitUntilCompleted]; }
            [t getBytes:p bytesPerRow:pitch fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:l]; judge(f, p, pitch, w, h, bytes, l, cleared); free(p);
        }
    }
    printf(" | copy");
    for (NSUInteger l = 0; l < t.mipmapLevelCount; ++l) {
        const NSUInteger w = at(t.width, l), h = at(t.height, l), pitch = (w * bytes + 255) & ~255ul; id<MTLBuffer> down = [dev newBufferWithLength:pitch * h options:MTLResourceStorageModeShared]; memset(down.contents, 0x33, down.length);
        id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
        [e copyFromTexture:t sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:down destinationOffset:0 destinationBytesPerRow:pitch destinationBytesPerImage:pitch * h];
        [e endEncoding]; [b commit]; [b waitUntilCompleted]; if (b.error) printf(" ERROR"); judge(f, down.contents, pitch, w, h, bytes, l, cleared);
    }
}
int main(void)
{
    @autoreleasepool {
        dev = MTLCreateSystemDefaultDevice(); queue = [dev newCommandQueue]; printf("%s\n", dev.name.UTF8String);
        const struct { const char *name; MTLPixelFormat format; NSUInteger bytes; } kinds[] = {{"depth32", MTLPixelFormatDepth32Float, 4}, {"depth16", MTLPixelFormatDepth16Unorm, 2}};
        const struct { const char *name; MTLStorageMode mode; } places[] = {{"shared", MTLStorageModeShared}, {"managed", MTLStorageModeManaged}, {"private", MTLStorageModePrivate}};
        const struct { NSUInteger w, h, levels; } sizes[] = {{8, 8, 1}, {8, 8, 4}, {64, 40, 3}, {200, 120, 8}};
        for (int k = 0; k < 2; ++k) for (int p = 0; p < 3; ++p) for (int s = 0; s < 4; ++s) @autoreleasepool {
            MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:kinds[k].format width:sizes[s].w height:sizes[s].h mipmapped:NO];
            d.mipmapLevelCount = sizes[s].levels; d.storageMode = places[p].mode; d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
            for (int cleared = 0; cleared < 2; ++cleared) {
                if (!cleared && places[p].mode == MTLStorageModePrivate) continue;
                printf("%s %s %lux%lu, %lu levels, %s:", kinds[k].name, places[p].name, sizes[s].w, sizes[s].h, sizes[s].levels, cleared ? "cleared" : "written");
                id<MTLTexture> t = [dev newTextureWithDescriptor:d]; if (!t) { printf(" NO PICTURE\n"); continue; }
                for (NSUInteger l = 0; l < sizes[s].levels; ++l) {
                    const NSUInteger w = at(sizes[s].w, l), h = at(sizes[s].h, l), pitch = w * kinds[k].bytes;
                    if (cleared) {
                        MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor]; r.depthAttachment.texture = t; r.depthAttachment.level = l; r.depthAttachment.loadAction = MTLLoadActionClear;
                        r.depthAttachment.clearDepth = (double)(l + 1) / 16; r.depthAttachment.storeAction = MTLStoreActionStore;
                        id<MTLCommandBuffer> b = [queue commandBuffer]; [[b renderCommandEncoderWithDescriptor:r] endEncoding]; [b commit]; [b waitUntilCompleted]; if (b.error) printf(" (clearing failed)");
                    } else {
                        unsigned char *q = malloc(pitch * h); for (NSUInteger y = 0; y < h; ++y) for (NSUInteger x = 0; x < w; ++x) put(kinds[k].format, q + y * pitch + x * kinds[k].bytes, valueOf(l, x, y));
                        [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:l withBytes:q bytesPerRow:pitch]; free(q);
                    }
                }
                look(t, kinds[k].bytes, cleared); printf("\n"); fflush(stdout);
            }
        }
    }
}

// copyedge: what the blit encoder's copies do when the region reaches past an edge. Runs on Apple's driver and on ours; prints one line per case: the command's error, then what
// lies in the destination afterwards, one group per row ("/") and per slice or depth plane ("//"). ".." is untouched (it begins as 0x11 everywhere), "xyz" is the source's
// column, row and plane (in blocks for compressed formats). The same text on both drivers means the same behaviour: run it here, run it there, diff.
//   copyedge            all cases, shared and private memory
//   copyedge WORD       only cases with WORD in their name
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> queue; static const char *only;
typedef struct { MTLTextureType type; NSUInteger w, h, d, mips; } Shape; // d: the depth of a 3D texture, else the number of slices; mips 0: all levels
typedef enum { TT, BT, TB, TS, TW } Kind;                                // texture to texture, buffer to texture, texture to buffer; so many slices (size.width) and levels (size.height); whole textures
typedef struct { const char *name; Kind kind; MTLPixelFormat format; unsigned block, bytes; Shape from; NSUInteger slice, level; MTLOrigin origin; MTLSize size;
                 Shape to; NSUInteger toSlice, toLevel; MTLOrigin toOrigin; NSUInteger row, image, length; int ask; } Case;   // row, image, length: of the buffer; length 0: as long as needed; ask 1: says 0 for the row's bytes, 2: for the image's
static NSUInteger at(NSUInteger v, NSUInteger level) { return MAX(v >> level, 1); }
static NSUInteger levels(Shape s) { if (s.mips) return s.mips; NSUInteger n = 1, m = MAX(MAX(s.w, s.h), s.type == MTLTextureType3D ? s.d : 1); while (m > 1) { m /= 2; ++n; } return n; }
static void put(unsigned char *p, unsigned bytes, NSUInteger x, NSUInteger y, NSUInteger z, NSUInteger level)
{
    if (bytes < 4) { memset(p, (int)(0x80 + (x & 7) + 8 * (y & 7)), bytes); return; }
    for (unsigned i = 0; i < bytes; i += 4) { p[i] = (unsigned char)(0x80 | x); p[i + 1] = (unsigned char)(0x80 | y); p[i + 2] = (unsigned char)(0x80 | z); p[i + 3] = (unsigned char)(0xc0 | level); }
}
static void show(const unsigned char *p, unsigned bytes)
{
    bool same = true, none = true; const unsigned step = bytes < 4 ? 1 : 4;
    for (unsigned i = 0; i < bytes; ++i) { if (p[i] != p[i % step]) same = false; if (p[i] != 0x11) none = false; }
    if (none) printf(" .. "); else if (!same) printf(" ???"); else if (bytes < 4) printf(" %x%x ", p[0] & 7, p[0] >> 3 & 7);
    else if ((p[3] & 0xf0) == 0xc0) { printf(" %x%x%x", p[0] & 15, p[1] & 15, p[2] & 15); if (p[3] & 15) printf("L%x", p[3] & 15); } else if (!p[0] && !p[1] && !p[2] && !p[3]) printf(" 0  "); else printf(" ?%02x", p[0]);
}
static id<MTLTexture> make(const Case *c, Shape s, MTLStorageMode storage, bool source)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor new]; const bool deep = s.type == MTLTextureType3D;
    d.textureType = s.type; d.pixelFormat = c->format; d.width = s.w; d.height = s.h; d.depth = deep ? s.d : 1; d.arrayLength = deep ? 1 : s.d;
    d.mipmapLevelCount = levels(s); d.storageMode = storage; d.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> t = [dev newTextureWithDescriptor:d]; id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
    for (NSUInteger l = 0; l < d.mipmapLevelCount; ++l) {
        const NSUInteger lw = at(s.w, l), lh = at(s.h, l), bw = (lw + c->block - 1) / c->block, bh = (lh + c->block - 1) / c->block, row = (bw * c->bytes + 255) & ~255ul, planes = deep ? at(s.d, l) : s.d;
        for (NSUInteger z = 0; z < planes; ++z) {
            id<MTLBuffer> up = [dev newBufferWithLength:row * bh options:MTLResourceStorageModeShared]; memset(up.contents, 0x11, up.length);
            if (source) for (NSUInteger y = 0; y < bh; ++y) for (NSUInteger x = 0; x < bw; ++x) put((unsigned char *)up.contents + y * row + x * c->bytes, c->bytes, x, y, z, l);
            [e copyFromBuffer:up sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * bh sourceSize:MTLSizeMake(lw, lh, 1) toTexture:t destinationSlice:deep ? 0 : z destinationLevel:l destinationOrigin:MTLOriginMake(0, 0, deep ? z : 0)];
        }
    }
    [e endEncoding]; [b commit]; [b waitUntilCompleted];
    if (b.error) printf("  (filling failed: %s) ", b.error.localizedDescription.UTF8String);
    return t;
}
static void result(const Case *c, id<MTLCommandBuffer> b) { [b commit]; [b waitUntilCompleted]; printf("%-46s %s |", c->name, b.error ? b.error.localizedDescription.UTF8String : "ok"); }
static void run(const Case *c, MTLStorageMode storage)
{
    if (only && !strstr(c->name, only)) return;
    @autoreleasepool {
        const NSUInteger blocks = (c->size.width + c->block - 1) / c->block, rows = (c->size.height + c->block - 1) / c->block, planes = MAX(c->size.depth, 1);
        const NSUInteger row = c->row ? c->row : MAX((blocks * c->bytes + 255) & ~255ul, 256), image = c->image ? c->image : row * MAX(rows, 1), askRow = c->ask & 1 ? 0 : row, askImage = c->ask & 2 ? 0 : image, length = c->length ? c->length : image * planes;
        const bool toBuffer = c->kind == TB, fromBuffer = c->kind == BT;
        id<MTLTexture> s = !fromBuffer ? make(c, c->from, storage, true) : nil, d = !toBuffer ? make(c, c->to, storage, false) : nil;
        id<MTLBuffer> bytes = toBuffer || fromBuffer ? [dev newBufferWithLength:length options:MTLResourceStorageModeShared] : nil; if (bytes) memset(bytes.contents, 0x11, length);
        if (fromBuffer) for (NSUInteger z = 0; z < planes; ++z) for (NSUInteger y = 0; y < rows; ++y) for (NSUInteger x = 0; x < blocks; ++x) {
            const NSUInteger o = z * image + y * row + x * c->bytes; if (o + c->bytes <= length) put((unsigned char *)bytes.contents + o, c->bytes, x, y, z, 0);
        }
        id<MTLCommandBuffer> b = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
        if (c->kind == TT) [e copyFromTexture:s sourceSlice:c->slice sourceLevel:c->level sourceOrigin:c->origin sourceSize:c->size toTexture:d destinationSlice:c->toSlice destinationLevel:c->toLevel destinationOrigin:c->toOrigin];
        if (c->kind == BT) [e copyFromBuffer:bytes sourceOffset:0 sourceBytesPerRow:askRow sourceBytesPerImage:askImage sourceSize:c->size toTexture:d destinationSlice:c->toSlice destinationLevel:c->toLevel destinationOrigin:c->toOrigin];
        if (c->kind == TB) [e copyFromTexture:s sourceSlice:c->slice sourceLevel:c->level sourceOrigin:c->origin sourceSize:c->size toBuffer:bytes destinationOffset:0 destinationBytesPerRow:askRow destinationBytesPerImage:askImage];
        if (c->kind == TS) [e copyFromTexture:s sourceSlice:c->slice sourceLevel:c->level toTexture:d destinationSlice:c->toSlice destinationLevel:c->toLevel sliceCount:c->size.width levelCount:c->size.height];
        if (c->kind == TW) [e copyFromTexture:s toTexture:d];
        [e endEncoding]; result(c, b);
        if (toBuffer) {
            for (NSUInteger z = 0; z < planes; ++z) { for (NSUInteger y = 0; y < MAX(rows, 1); ++y) { for (NSUInteger x = 0; x < MAX(blocks, 1); ++x) {
                const NSUInteger o = z * image + y * row + x * c->bytes; if (o + c->bytes <= length) show((unsigned char *)bytes.contents + o, c->bytes); else printf(" end"); } printf(" /"); } printf("/"); }
            printf("\n"); return;
        }
        const bool deep = c->to.type == MTLTextureType3D; const NSUInteger first = MIN(c->toLevel, d.mipmapLevelCount - 1), last = c->kind == TT || fromBuffer ? first : d.mipmapLevelCount - 1;
        for (NSUInteger seen = c->kind == TT || fromBuffer ? first : 0; seen <= last; ++seen) {
        if (seen && last > first) printf(" level %lu:", seen);
        const NSUInteger lw = at(c->to.w, seen), lh = at(c->to.h, seen), bw = (lw + c->block - 1) / c->block, bh = (lh + c->block - 1) / c->block, pitch = (bw * c->bytes + 255) & ~255ul, all = deep ? at(c->to.d, seen) : c->to.d;
        for (NSUInteger z = 0; z < all; ++z) {
            id<MTLBuffer> down = [dev newBufferWithLength:pitch * bh options:MTLResourceStorageModeShared]; id<MTLCommandBuffer> r = [queue commandBuffer]; id<MTLBlitCommandEncoder> f = [r blitCommandEncoder];
            [f copyFromTexture:d sourceSlice:deep ? 0 : z sourceLevel:seen sourceOrigin:MTLOriginMake(0, 0, deep ? z : 0) sourceSize:MTLSizeMake(lw, lh, 1) toBuffer:down destinationOffset:0 destinationBytesPerRow:pitch destinationBytesPerImage:pitch * bh];
            [f endEncoding]; [r commit]; [r waitUntilCompleted]; if (r.error) printf(" (reading failed)");
            for (NSUInteger y = 0; y < bh; ++y) { for (NSUInteger x = 0; x < bw; ++x) show((unsigned char *)down.contents + y * pitch + x * c->bytes, c->bytes); printf(" /"); }
            printf("/");
        } }
        printf("\n");
    }
}
#define RGBA MTLPixelFormatRGBA8Unorm, 1, 4
#define ASTC MTLPixelFormatASTC_4x4_LDR, 4, 16
#define BC3 MTLPixelFormatBC3_RGBA, 4, 16
#define BC1 MTLPixelFormatBC1_RGBA, 4, 8
#define DEPTH MTLPixelFormatDepth32Float, 1, 4
#define R8 MTLPixelFormatR8Unorm, 1, 1
int main(int argc, char **argv)
{
    @autoreleasepool {
        only = argc > 1 ? argv[1] : NULL;
        dev = MTLCreateSystemDefaultDevice(); queue = [dev newCommandQueue]; printf("%s\n", dev.name.UTF8String);
        const MTLTextureType T2 = MTLTextureType2D, TA = MTLTextureType2DArray, T3 = MTLTextureType3D;
        const Shape s8 = {T2, 8, 8, 1}, s16 = {T2, 16, 16, 1}, s10 = {T2, 10, 10, 1}, a4 = {TA, 4, 4, 3}, v4 = {T3, 4, 4, 4}, s4 = {T2, 4, 4, 1}, one = {T2, 8, 8, 1, 1}, two = {T2, 8, 8, 1, 2}, line = {MTLTextureType1D, 8, 1, 1, 1}, big = {T2, 40, 40, 1, 1}, dot = {T2, 1, 1, 1}, five = {T2, 5, 5, 1}, v2 = {T3, 2, 2, 2};
        const MTLOrigin o = {0, 0, 0}; const MTLSize four = {4, 4, 1};
        const Case all[] = {
            {"rgba8 inside", TT, RGBA, s8, 0, 0, {1, 1, 0}, four, s8, 0, 0, {2, 2, 0}},
            {"rgba8 past the source's edge", TT, RGBA, s8, 0, 0, {6, 6, 0}, four, s8, 0, 0, o},
            {"rgba8 past the destination's edge", TT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {6, 6, 0}},
            {"rgba8 past both edges", TT, RGBA, s8, 0, 0, {5, 6, 0}, {8, 8, 1}, s8, 0, 0, {2, 1, 0}},
            {"rgba8 larger than both (level 2)", TT, RGBA, s8, 0, 2, o, four, s8, 0, 2, o},
            {"rgba8 origin outside", TT, RGBA, s8, 0, 0, {9, 0, 0}, four, s8, 0, 0, o},
            {"rgba8 origin outside both ways", TT, RGBA, s8, 0, 0, {9, 20, 0}, four, s8, 0, 0, o},
            {"rgba8 origin on the edge", TT, RGBA, s8, 0, 0, {8, 8, 0}, four, s8, 0, 0, o},
            {"rgba8 destination origin outside", TT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {9, 0, 0}},
            {"rgba8 nothing (0 wide)", TT, RGBA, s8, 0, 0, o, {0, 4, 1}, s8, 0, 0, o},
            {"rgba8 nothing (0 high)", TT, RGBA, s8, 0, 0, o, {4, 0, 1}, s8, 0, 0, o},
            {"rgba8 depth 0", TT, RGBA, s8, 0, 0, o, {4, 4, 0}, s8, 0, 0, o},
            {"rgba8 depth 2 on a flat one", TT, RGBA, s8, 0, 0, o, {4, 4, 2}, s8, 0, 0, o},
            {"rgba8 z 1 in a flat source", TT, RGBA, s8, 0, 0, {0, 0, 1}, four, s8, 0, 0, o},
            {"rgba8 z 1 in a flat destination", TT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {0, 0, 1}},
            {"r8 past the source's edge, odd", TT, R8, s8, 0, 0, {5, 5, 0}, {7, 5, 1}, s8, 0, 0, {1, 1, 0}},
            {"astc4x4 inside", TT, ASTC, s16, 0, 0, {4, 4, 0}, {8, 8, 1}, s16, 0, 0, o},
            {"astc4x4 level 2x2, size 2x2", TT, ASTC, s16, 0, 3, o, {2, 2, 1}, s16, 0, 3, o},
            {"astc4x4 level 2x2, a whole block", TT, ASTC, s16, 0, 3, o, four, s16, 0, 3, o},
            {"astc4x4 level 2x2, two blocks", TT, ASTC, s16, 0, 3, o, {8, 8, 1}, s16, 0, 0, o},
            {"astc4x4 10x10, rounded up to 12", TT, ASTC, s10, 0, 0, o, {12, 12, 1}, s10, 0, 0, o},
            {"astc4x4 past the source's edge", TT, ASTC, s16, 0, 0, {8, 8, 0}, {16, 16, 1}, s16, 0, 0, o},
            {"astc4x4 past the destination's edge", TT, ASTC, s16, 0, 0, o, {16, 16, 1}, s16, 0, 0, {12, 8, 0}},
            {"astc4x4 size 5x5 (no whole blocks)", TT, ASTC, s16, 0, 0, o, {5, 5, 1}, s16, 0, 0, o},
            {"astc4x4 source origin 2,2", TT, ASTC, s16, 0, 0, {2, 2, 0}, four, s16, 0, 0, o},
            {"astc4x4 source origin 6,6, size 6", TT, ASTC, s16, 0, 0, {6, 6, 0}, {6, 6, 1}, s16, 0, 0, o},
            {"astc4x4 destination origin 2,2", TT, ASTC, s16, 0, 0, o, four, s16, 0, 0, {2, 2, 0}},
            {"astc4x4 10x10 origin 8, size 4", TT, ASTC, s10, 0, 0, {8, 8, 0}, four, s16, 0, 0, o},
            {"bc3 level 2x2, a whole block", TT, BC3, s16, 0, 3, o, four, s16, 0, 3, o},
            {"bc3 10x10, rounded up to 12", TT, BC3, s10, 0, 0, o, {12, 12, 1}, s10, 0, 0, o},
            {"bc3 past the source's edge", TT, BC3, s16, 0, 0, {8, 8, 0}, {16, 16, 1}, s16, 0, 0, o},
            {"bc1 past the source's edge", TT, BC1, s16, 0, 0, {8, 8, 0}, {16, 16, 1}, s16, 0, 0, o},
            {"slices inside", TT, RGBA, a4, 1, 0, o, {2, 2, 1}, a4, 2, 0, o},
            {"slices, depth 2", TT, RGBA, a4, 0, 0, o, {2, 2, 2}, a4, 1, 0, o},
            {"slices, z 1 in the source", TT, RGBA, a4, 0, 0, {0, 0, 1}, {2, 2, 1}, a4, 0, 0, o},
            {"slices, z 1 in the destination", TT, RGBA, a4, 0, 0, o, {2, 2, 1}, a4, 0, 0, {0, 0, 1}},
            {"slice 3 of 3 in the source", TT, RGBA, a4, 3, 0, o, {2, 2, 1}, a4, 0, 0, o},
            {"slice 3 of 3 in the destination", TT, RGBA, a4, 0, 0, o, {2, 2, 1}, a4, 3, 0, o},
            {"slice 1 of a flat source", TT, RGBA, s4, 1, 0, o, {2, 2, 1}, s4, 0, 0, o},
            {"slice 1 of a flat destination", TT, RGBA, s4, 0, 0, o, {2, 2, 1}, s4, 1, 0, o},
            {"level past the last in the source", TT, RGBA, s4, 0, 3, o, {1, 1, 1}, s4, 0, 0, o},
            {"level past the last in the destination", TT, RGBA, s4, 0, 0, o, {1, 1, 1}, s4, 0, 3, o},
            {"3D inside", TT, RGBA, v4, 0, 0, {1, 1, 1}, {2, 2, 2}, v4, 0, 0, {0, 0, 2}},
            {"3D past the source's depth", TT, RGBA, v4, 0, 0, {0, 0, 2}, {2, 2, 4}, v4, 0, 0, o},
            {"3D past the destination's depth", TT, RGBA, v4, 0, 0, o, {2, 2, 4}, v4, 0, 0, {0, 0, 2}},
            {"3D past every edge of the source", TT, RGBA, v4, 0, 0, {3, 3, 3}, {3, 3, 3}, v4, 0, 0, o},
            {"3D z outside the source", TT, RGBA, v4, 0, 0, {0, 0, 9}, {2, 2, 1}, v4, 0, 0, o},
            {"3D z outside the destination", TT, RGBA, v4, 0, 0, o, {2, 2, 1}, v4, 0, 0, {0, 0, 9}},
            {"3D depth 0", TT, RGBA, v4, 0, 0, {0, 0, 1}, {2, 2, 0}, v4, 0, 0, o},
            {"3D level 1 (2x2x2), size 4x4x4", TT, RGBA, v4, 0, 1, o, {4, 4, 4}, v4, 0, 1, o},
            {"3D to flat, depth 2", TT, RGBA, v4, 0, 0, {0, 0, 1}, {2, 2, 2}, s4, 0, 0, o},
            {"3D to slices, depth 2", TT, RGBA, v4, 0, 0, {0, 0, 1}, {2, 2, 2}, a4, 1, 0, o},
            {"slices to 3D, depth 2", TT, RGBA, a4, 1, 0, o, {2, 2, 2}, v4, 0, 0, {0, 0, 1}},
            {"flat to 3D, depth 2", TT, RGBA, s4, 0, 0, o, {2, 2, 2}, v4, 0, 0, {0, 0, 1}},
            {"3D to flat, depth 0", TT, RGBA, v4, 0, 0, {0, 0, 1}, {2, 2, 0}, s4, 0, 0, o},
            {"flat to 3D, depth 0", TT, RGBA, s4, 0, 0, o, {2, 2, 0}, v4, 0, 0, {0, 0, 1}},
            {"flat to 3D, z 5 in the source", TT, RGBA, s4, 0, 0, {0, 0, 5}, {2, 2, 1}, v4, 0, 0, {0, 0, 1}},
            {"slices to 3D, slice 1, depth 3", TT, RGBA, a4, 1, 0, o, {2, 2, 3}, v4, 0, 0, {0, 0, 3}},
            {"level 1 of 1 in the source", TT, RGBA, one, 0, 1, o, four, s8, 0, 0, o},
            {"level 1 of 1 in the destination", TT, RGBA, s8, 0, 0, o, four, one, 0, 1, o},
            {"level 2 of 2 in the source", TT, RGBA, two, 0, 2, o, four, s8, 0, 0, o},
            {"level 9 of 2 in the source", TT, RGBA, two, 0, 9, o, four, s8, 0, 0, o},
            {"level 2 of 2 in the destination", TT, RGBA, s8, 0, 0, o, four, two, 0, 2, o},
            {"slice 7 of 3 in the source", TT, RGBA, a4, 7, 0, o, {2, 2, 1}, a4, 0, 0, o},
            {"slice 7 of 3 in the destination", TT, RGBA, a4, 0, 0, o, {2, 2, 1}, a4, 7, 0, o},
            {"slice 3 of 3, level 1, in the source", TT, RGBA, a4, 3, 1, o, {2, 2, 1}, a4, 0, 0, o},
            {"1D past the source's edge", TT, RGBA, line, 0, 0, {6, 0, 0}, {4, 1, 1}, line, 0, 0, o},
            {"1D 0 high", TT, RGBA, line, 0, 0, {6, 0, 0}, {2, 0, 1}, line, 0, 0, o},
            {"1D 3 high", TT, RGBA, line, 0, 0, {6, 0, 0}, {2, 3, 1}, line, 0, 0, o},
            {"depth32 past the source's edge", TT, DEPTH, s8, 0, 0, {6, 6, 0}, four, s8, 0, 0, o},
            {"depth32 past the destination's edge", TT, DEPTH, s8, 0, 0, o, four, s8, 0, 0, {6, 6, 0}},
            {"one texel over a large one", TT, RGBA, dot, 0, 0, o, {40, 40, 1}, big, 0, 0, o},
            {"buffer to texture, says 0 bytes a row", BT, RGBA, s8, 0, 0, o, {4, 3, 1}, s8, 0, 0, o, 16, 48, 0, 3},
            {"buffer to texture, 0 a row, one row", BT, RGBA, s8, 0, 0, o, {4, 1, 1}, s8, 0, 0, o, 16, 16, 0, 3},
            {"buffer to texture, 0 a row, past the edge", BT, RGBA, s8, 0, 0, o, {4, 3, 1}, s8, 0, 0, {6, 0, 0}, 16, 48, 0, 3},
            {"buffer to texture, 3D, says 0 an image", BT, RGBA, v4, 0, 0, o, {4, 3, 2}, v4, 0, 0, o, 16, 48, 0, 2},
            {"buffer to texture, 3D, images closer", BT, RGBA, v4, 0, 0, o, {4, 3, 2}, v4, 0, 0, o, 16, 32, 96},
            {"buffer to texture, one row, 8 bytes a row", BT, RGBA, s8, 0, 0, o, {4, 1, 1}, s8, 0, 0, o, 8, 8, 16},
            {"buffer to texture, astc says 0 a row", BT, ASTC, s16, 0, 0, o, {8, 8, 1}, s16, 0, 0, o, 32, 64, 0, 3},
            {"buffer to texture, depth32 past the edge", BT, DEPTH, s8, 0, 0, o, four, s8, 0, 0, {6, 5, 0}},
            {"texture to buffer, says 0 bytes a row", TB, RGBA, s8, 0, 0, o, {4, 3, 1}, s8, 0, 0, o, 16, 48, 0, 3},
            {"texture to buffer, 0 a row, one row", TB, RGBA, s8, 0, 0, o, {4, 1, 1}, s8, 0, 0, o, 16, 16, 0, 3},
            {"texture to buffer, 3D, says 0 an image", TB, RGBA, v4, 0, 0, o, {4, 3, 2}, v4, 0, 0, o, 16, 48, 0, 2},
            {"texture to buffer, 3D, images closer", TB, RGBA, v4, 0, 0, o, {4, 3, 2}, v4, 0, 0, o, 16, 32, 96},
            {"texture to buffer, level 1 of 1", TB, RGBA, one, 0, 1, o, four, s8, 0, 0, o},
            {"texture to buffer, level 2 of 2", TB, RGBA, two, 0, 2, o, four, s8, 0, 0, o},
            {"texture to buffer, depth32 past the edge", TB, DEPTH, s8, 0, 0, {6, 5, 0}, four, s8, 0, 0, o},
            {"level 1 of 1 in the source, 8x8", TT, RGBA, one, 0, 1, o, {8, 8, 1}, s8, 0, 0, o},
            {"level 1 of 1 in the destination, 8x8", TT, RGBA, s8, 0, 0, o, {8, 8, 1}, one, 0, 1, o},
            {"level 1 of 1, texture to buffer, 8x8", TB, RGBA, one, 0, 1, o, {8, 8, 1}, s8, 0, 0, o},
            {"level 1 of 1, buffer to texture, 8x8", BT, RGBA, s8, 0, 0, o, {8, 8, 1}, one, 0, 1, o},
            {"levels all of 8x8 to 4x4", TS, RGBA, s8, 0, 0, o, {1, 3, 1}, s4, 0, 0, o},
            {"levels 1.. of 8x8 to 4x4", TS, RGBA, s8, 0, 1, o, {1, 3, 1}, s4, 0, 0, o},
            {"levels all of 4x4 to 8x8", TS, RGBA, s4, 0, 0, o, {1, 3, 1}, s8, 0, 0, o},
            {"levels one too many", TS, RGBA, s4, 0, 0, o, {1, 4, 1}, s4, 0, 0, o},
            {"levels 0", TS, RGBA, s4, 0, 0, o, {1, 0, 1}, s4, 0, 0, o},
            {"levels of slices, one slice too many", TS, RGBA, a4, 1, 0, o, {3, 1, 1}, a4, 0, 0, o},
            {"levels of 3D", TS, RGBA, v4, 0, 0, o, {1, 3, 1}, v4, 0, 0, o},
            {"levels astc 10x10", TS, ASTC, s10, 0, 0, o, {1, 4, 1}, s10, 0, 0, o},
            {"whole 8x8 to 4x4", TW, RGBA, s8, 0, 0, o, {1, 1, 1}, s4, 0, 0, o},
            {"whole 4x4 to 8x8", TW, RGBA, s4, 0, 0, o, {1, 1, 1}, s8, 0, 0, o},
            {"whole 8x8, 1 level, to 4x4", TW, RGBA, one, 0, 0, o, {1, 1, 1}, s4, 0, 0, o},
            {"whole 8x8 to 8x8 with 2 levels", TW, RGBA, s8, 0, 0, o, {1, 1, 1}, two, 0, 0, o},
            {"whole slices to flat", TW, RGBA, a4, 0, 0, o, {1, 1, 1}, s4, 0, 0, o},
            {"1D to 2D, 3 high", TT, RGBA, line, 0, 0, o, {4, 3, 1}, s8, 0, 0, {0, 2, 0}},
            {"1D to 2D, 0 high", TT, RGBA, line, 0, 0, o, {4, 0, 1}, s8, 0, 0, {0, 2, 0}},
            {"1D to 2D, y 1 in the source", TT, RGBA, line, 0, 0, {0, 1, 0}, {4, 1, 1}, s8, 0, 0, {0, 2, 0}},
            {"2D to 1D, 3 high", TT, RGBA, s8, 0, 0, {0, 2, 0}, {4, 3, 1}, line, 0, 0, o},
            {"2D to 1D, 0 high, y 1", TT, RGBA, s8, 0, 0, {0, 2, 0}, {4, 0, 1}, line, 0, 0, {0, 1, 0}},
            {"2D to 1D, 0 high", TT, RGBA, s8, 0, 0, {0, 2, 0}, {4, 0, 1}, line, 0, 0, o},
            {"2D to 1D, y 1", TT, RGBA, s8, 0, 0, {0, 2, 0}, {4, 1, 1}, line, 0, 0, {0, 1, 0}},
            {"buffer to texture, 1D, y 1", BT, RGBA, line, 0, 0, o, {4, 1, 1}, line, 0, 0, {0, 1, 0}},
            {"buffer to texture, 1D, 3 high", BT, RGBA, line, 0, 0, o, {4, 3, 1}, line, 0, 0, o},
            {"buffer to texture, 1D, 0 high", BT, RGBA, line, 0, 0, o, {4, 0, 1}, line, 0, 0, o},
            {"texture to buffer, 1D, 3 high", TB, RGBA, line, 0, 0, o, {4, 3, 1}, line, 0, 0, o},
            {"texture to buffer, 1D, 0 high", TB, RGBA, line, 0, 0, o, {4, 0, 1}, line, 0, 0, o},
            {"whole 10x10 to 5x5", TW, RGBA, s10, 0, 0, o, {1, 1, 1}, five, 0, 0, o},
            {"whole 8x8 to 1x1", TW, RGBA, s8, 0, 0, o, {1, 1, 1}, dot, 0, 0, o},
            {"whole 3D 4x4x4 to 2x2x2", TW, RGBA, v4, 0, 0, o, {1, 1, 1}, v2, 0, 0, o},
            {"buffer to texture, inside", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {2, 2, 0}},
            {"buffer to texture, past the edge", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {6, 5, 0}},
            {"buffer to texture, origin outside", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {9, 0, 0}},
            {"buffer to texture, level 2 (2x2), 4x4", BT, RGBA, s8, 0, 0, o, four, s8, 0, 2, o},
            {"buffer to texture, 0 wide", BT, RGBA, s8, 0, 0, o, {0, 4, 1}, s8, 0, 0, o},
            {"buffer to texture, 0 high", BT, RGBA, s8, 0, 0, o, {4, 0, 1}, s8, 0, 0, o},
            {"buffer to texture, depth 0", BT, RGBA, s8, 0, 0, o, {4, 4, 0}, s8, 0, 0, o},
            {"buffer to texture, depth 2 on a flat one", BT, RGBA, s8, 0, 0, o, {4, 4, 2}, s8, 0, 0, o},
            {"buffer to texture, z 1 on a flat one", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {0, 0, 1}},
            {"buffer to texture, buffer too short", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, o, 256, 1024, 512},
            {"buffer to texture, rows closer than wide", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, o, 8, 32, 64},
            {"buffer to texture, rows of 20 bytes", BT, RGBA, s8, 0, 0, o, four, s8, 0, 0, {6, 6, 0}, 20, 80},
            {"buffer to texture, 3D past the depth", BT, RGBA, v4, 0, 0, o, {2, 2, 3}, v4, 0, 0, {0, 0, 2}},
            {"buffer to texture, 3D depth 0", BT, RGBA, v4, 0, 0, o, {2, 2, 0}, v4, 0, 0, {0, 0, 2}},
            {"buffer to texture, slices, depth 2", BT, RGBA, a4, 0, 0, o, {2, 2, 2}, a4, 1, 0, o},
            {"buffer to texture, slice 3 of 3", BT, RGBA, a4, 0, 0, o, {2, 2, 1}, a4, 3, 0, o},
            {"buffer to texture, slice 1 of a flat one", BT, RGBA, s4, 0, 0, o, {2, 2, 1}, s4, 1, 0, o},
            {"buffer to texture, level past the last", BT, RGBA, s4, 0, 0, o, {1, 1, 1}, s4, 0, 3, o},
            {"buffer to texture, astc level 2x2, block", BT, ASTC, s16, 0, 0, o, four, s16, 0, 3, o},
            {"buffer to texture, astc 10x10, 12x12", BT, ASTC, s10, 0, 0, o, {12, 12, 1}, s10, 0, 0, o},
            {"buffer to texture, astc past the edge", BT, ASTC, s16, 0, 0, o, {16, 16, 1}, s16, 0, 0, {8, 12, 0}},
            {"buffer to texture, astc origin 2,2", BT, ASTC, s16, 0, 0, o, four, s16, 0, 0, {2, 2, 0}},
            {"buffer to texture, bc3 past the edge", BT, BC3, s16, 0, 0, o, {16, 16, 1}, s16, 0, 0, {8, 12, 0}},
            {"texture to buffer, inside", TB, RGBA, s8, 0, 0, {2, 2, 0}, four, s8, 0, 0, o},
            {"texture to buffer, past the edge", TB, RGBA, s8, 0, 0, {6, 5, 0}, four, s8, 0, 0, o},
            {"texture to buffer, origin outside", TB, RGBA, s8, 0, 0, {9, 0, 0}, four, s8, 0, 0, o},
            {"texture to buffer, level 2 (2x2), 4x4", TB, RGBA, s8, 0, 2, o, four, s8, 0, 0, o},
            {"texture to buffer, 0 wide", TB, RGBA, s8, 0, 0, o, {0, 4, 1}, s8, 0, 0, o},
            {"texture to buffer, 0 high", TB, RGBA, s8, 0, 0, o, {4, 0, 1}, s8, 0, 0, o},
            {"texture to buffer, depth 0", TB, RGBA, s8, 0, 0, o, {4, 4, 0}, s8, 0, 0, o},
            {"texture to buffer, depth 2 of a flat one", TB, RGBA, s8, 0, 0, o, {4, 4, 2}, s8, 0, 0, o},
            {"texture to buffer, z 1 of a flat one", TB, RGBA, s8, 0, 0, {0, 0, 1}, four, s8, 0, 0, o},
            {"texture to buffer, buffer too short", TB, RGBA, s8, 0, 0, o, four, s8, 0, 0, o, 256, 1024, 512},
            {"texture to buffer, rows closer than wide", TB, RGBA, s8, 0, 0, o, four, s8, 0, 0, o, 8, 32, 64},
            {"texture to buffer, rows of 20 bytes", TB, RGBA, s8, 0, 0, {6, 6, 0}, four, s8, 0, 0, o, 20, 80},
            {"texture to buffer, 3D past the depth", TB, RGBA, v4, 0, 0, {0, 0, 2}, {2, 2, 4}, v4, 0, 0, o},
            {"texture to buffer, 3D depth 0", TB, RGBA, v4, 0, 0, {0, 0, 2}, {2, 2, 0}, v4, 0, 0, o},
            {"texture to buffer, slices, depth 2", TB, RGBA, a4, 1, 0, o, {2, 2, 2}, a4, 0, 0, o},
            {"texture to buffer, slice 3 of 3", TB, RGBA, a4, 3, 0, o, {2, 2, 1}, a4, 0, 0, o},
            {"texture to buffer, slice 1 of a flat one", TB, RGBA, s4, 1, 0, o, {2, 2, 1}, s4, 0, 0, o},
            {"texture to buffer, level past the last", TB, RGBA, s4, 0, 3, o, {1, 1, 1}, s4, 0, 0, o},
            {"texture to buffer, astc level 2x2, block", TB, ASTC, s16, 0, 3, o, four, s16, 0, 0, o},
            {"texture to buffer, astc past the edge", TB, ASTC, s16, 0, 0, {8, 12, 0}, {16, 16, 1}, s16, 0, 0, o},
            {"texture to buffer, astc origin 2,2", TB, ASTC, s16, 0, 0, {2, 2, 0}, four, s16, 0, 0, o},
            {"texture to buffer, bc3 past the edge", TB, BC3, s16, 0, 0, {8, 12, 0}, {16, 16, 1}, s16, 0, 0, o},
        };
        for (int m = 0; m < 2; ++m) {
            printf("-- %s\n", m ? "private" : "shared");
            for (size_t i = 0; i < sizeof all / sizeof all[0]; ++i) { run(&all[i], m ? MTLStorageModePrivate : MTLStorageModeShared); fflush(stdout); }
        }
    }
}

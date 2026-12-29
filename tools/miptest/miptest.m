// tools/miptest: mipmaps of a whole texture and of views of it, on this GPU. Level 0 gets one color by a render pass, the others another one; after
// generateMipmapsForTexture: every level of the view has to have the color of its first level, and every other level its old one. Prints a line a case.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
static id<MTLDevice> gpu;
static id<MTLCommandQueue> queue;
static void clearLevel(id<MTLTexture> t, NSUInteger level, NSUInteger slice, double red, double green)
{
    id<MTLCommandBuffer> b = [queue commandBuffer];
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = t, p.colorAttachments[0].level = level, p.colorAttachments[0].slice = slice;
    p.colorAttachments[0].loadAction = MTLLoadActionClear, p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(red, green, 0, 1);
    [[b renderCommandEncoderWithDescriptor:p] endEncoding];
    [b commit], [b waitUntilCompleted];
}
static uint32_t pixel(id<MTLTexture> t, NSUInteger level, NSUInteger slice)
{
    const NSUInteger w = MAX(1, t.width >> level), h = MAX(1, t.height >> level);
    id<MTLBuffer> out = [gpu newBufferWithLength:w * 4 * h options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> b = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:slice sourceLevel:level sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1)
              toBuffer:out destinationOffset:0 destinationBytesPerRow:w * 4 destinationBytesPerImage:w * 4 * h];
    [e endEncoding], [b commit], [b waitUntilCompleted];
    return ((uint32_t *)out.contents)[(h / 2) * w + w / 2];
}
static int one(const char *name, NSRange levels, NSRange slices, MTLPixelFormat format, BOOL view)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:256 height:128 mipmapped:YES];
    d.mipmapLevelCount = 5, d.storageMode = MTLStorageModePrivate, d.textureType = MTLTextureType2DArray, d.arrayLength = 3;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | (format == MTLPixelFormatBGRA8Unorm ? 0 : MTLTextureUsagePixelFormatView);
    id<MTLTexture> whole = [gpu newTextureWithDescriptor:d];
    for (NSUInteger s = 0; s < 3; ++s) for (NSUInteger l = 0; l < 5; ++l) clearLevel(whole, l, s, 1, 0);
    for (NSUInteger s = slices.location; s < NSMaxRange(slices); ++s) clearLevel(whole, levels.location, s, 0, 1);
    id<MTLTexture> made = view ? [whole newTextureViewWithPixelFormat:format textureType:MTLTextureType2DArray levels:levels slices:slices] : whole;
    id<MTLCommandBuffer> b = [queue commandBuffer];
    id<MTLBlitCommandEncoder> e = [b blitCommandEncoder];
    [e generateMipmapsForTexture:made], [e endEncoding], [b commit], [b waitUntilCompleted];
    int wrong = 0;
    for (NSUInteger s = 0; s < 3; ++s) for (NSUInteger l = 0; l < 5; ++l) {
        const BOOL inside = NSLocationInRange(s, slices) && NSLocationInRange(l, levels);
        wrong += pixel(whole, l, s) != (inside ? 0xff00ff00u : 0xffff0000u);
    }
    printf("%-34s status %lu, %d of 15 levels wrong%s%s\n", name, (unsigned long)b.status, wrong, b.error ? ", " : "", b.error.localizedDescription.UTF8String ?: "");
    return wrong || b.status != MTLCommandBufferStatusCompleted;
}
int main(void)
{
    @autoreleasepool {
        gpu = MTLCreateSystemDefaultDevice(), queue = [gpu newCommandQueue];
        const NSRange all = NSMakeRange(0, 5), every = NSMakeRange(0, 3);
        int bad = one("the whole texture", all, every, MTLPixelFormatBGRA8Unorm, NO);
        bad += one("a view of all of it", all, every, MTLPixelFormatBGRA8Unorm, YES);
        bad += one("a view of levels 1 to 3, slice 1", NSMakeRange(1, 3), NSMakeRange(1, 1), MTLPixelFormatBGRA8Unorm, YES);
        bad += one("the same as sRGB", NSMakeRange(1, 3), NSMakeRange(1, 1), MTLPixelFormatBGRA8Unorm_sRGB, YES);
        printf("%s: %d of 4 cases bad\n", gpu.name.UTF8String, bad);
        return bad;
    }
}

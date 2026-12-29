// cageneric [FRAMES=20] [W=3040 H=1904] [OUT_DIR]: how long does CoreAnimation's generic pixel program take on this GPU, and does it draw the same as the special ones?
// CoreAnimation has one huge program that can do everything and compiles a small one for each combination of effects. WindowServer uses the huge one
// until the small one is there: the first pictures after a start, and the first time an effect appears. CA_FORCE_GENERIC_SHADERS=1 takes the huge one
// always, CA_DISABLE_GENERIC_SHADERS=1 never. Run it once with each and compare times and pixels. Each scene is one full-screen layer tree with other effects.
// clang -fobjc-arc -arch arm64 -mmacosx-version-min=14 -framework Metal -framework QuartzCore -framework Foundation -framework CoreGraphics cageneric.m -o cageneric
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
static CGColorRef color(double r, double g, double b, double a) { return CGColorCreateSRGB(r, g, b, a); }
static CGImageRef picture(int w, int h) {
    CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, s, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    for (int i = 0; i < 64; ++i) {
        CGContextSetRGBFillColor(c, (i * 37 % 64) / 63.0, (i * 11 % 64) / 63.0, (i * 53 % 64) / 63.0, i % 5 ? 1 : 0.5);
        CGContextFillRect(c, CGRectMake(i % 8 * w / 8.0, i / 8 * h / 8.0, w / 8.0, h / 8.0));
    }
    return CGBitmapContextCreateImage(c);
}
static CALayer *scene(int kind, double w, double h) {
    CALayer *root = [CALayer layer]; root.frame = CGRectMake(0, 0, w, h); root.backgroundColor = color(0.1, 0.2, 0.3, 1);
    CALayer *full = [CALayer layer]; full.frame = root.bounds;
    CGImageRef p = picture(512, 512);
    switch (kind) {
    case 0: full.contents = (__bridge id)p; [root addSublayer:full]; break;                                     // a picture, like the desktop's background
    case 1: full.contents = (__bridge id)p; full.opacity = 0.7; [root addSublayer:full]; break;                 // half transparent
    case 2: full.contents = (__bridge id)p; full.cornerRadius = 80; full.masksToBounds = YES; full.cornerCurve = kCACornerCurveContinuous; [root addSublayer:full]; break;
    case 3: { CAGradientLayer *g = [CAGradientLayer layer]; g.frame = root.bounds; g.colors = @[(__bridge id)color(1, 0, 0, 1), (__bridge id)color(0, 1, 0, 0.5), (__bridge id)color(0, 0, 1, 1)]; [root addSublayer:g]; break; }
    case 4: full.frame = CGRectInset(root.bounds, 120, 120); full.backgroundColor = color(1, 1, 1, 1); full.shadowOpacity = 0.6; full.shadowRadius = 40; full.cornerRadius = 30; [root addSublayer:full]; break;
    case 5: { full.contents = (__bridge id)p; CALayer *m = [CALayer layer]; m.frame = root.bounds; m.contents = (__bridge id)picture(64, 64); full.mask = m; [root addSublayer:full]; break; }
    case 6: full.contents = (__bridge id)p; full.compositingFilter = @"multiplyBlendMode"; [root addSublayer:full]; break;
    case 7: for (int i = 0; i < 12; ++i) {                                                                       // windows
        CALayer *l = [CALayer layer]; l.frame = CGRectMake(40 + i * w / 16, 40 + i * h / 20, w / 3, h / 3); l.backgroundColor = color(1 - i / 12.0, 1, i / 12.0, 0.8);
        l.cornerRadius = 24; l.borderWidth = 3; l.borderColor = color(0, 0, 0, 1); l.shadowOpacity = 0.4; l.shadowRadius = 20; [root addSublayer:l]; } break;
    }
    return root;
}
int main(int c, char **v) { @autoreleasepool {
    const int frames = c > 1 ? atoi(v[1]) : 20, w = c > 3 ? atoi(v[2]) : 3040, h = c > 3 ? atoi(v[3]) : 1904;
    static const char *names[] = {"picture", "transparent", "round corners", "gradient", "shadow", "mask", "multiply", "twelve windows"};
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue];
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate;
    id<MTLTexture> x = [d newTextureWithDescriptor:t]; id<MTLBuffer> b = [d newBufferWithLength:(NSUInteger)w * h * 4 options:MTLResourceStorageModeShared];
    fprintf(stderr, "%s\n", d.name.UTF8String);
    for (int kind = 0; kind < 8; ++kind) { @autoreleasepool {
        CARenderer *r = [CARenderer rendererWithMTLTexture:x options:@{kCARendererMetalCommandQueue: q}];
        [CATransaction begin]; [CATransaction setDisableActions:YES]; r.layer = scene(kind, w, h); r.bounds = CGRectMake(0, 0, w, h); [CATransaction commit]; [CATransaction flush];
        double best = 1e9, all = 0, first = 0;
        for (int f = 0; f < frames; ++f) { @autoreleasepool {
            id<MTLCommandBuffer> mark = [q commandBuffer]; [mark commit]; [mark waitUntilCompleted]; const double from = CACurrentMediaTime();
            [r beginFrameAtTime:CACurrentMediaTime() timeStamp:NULL]; [r addUpdateRect:r.bounds]; [r render]; [r endFrame];
            id<MTLCommandBuffer> after = [q commandBuffer];
            id<MTLBlitCommandEncoder> e = [after blitCommandEncoder];                                          // behind the picture: its end is the picture's end
            if (f == frames - 1) [e copyFromTexture:x sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:w * 4 destinationBytesPerImage:0];
            else [e fillBuffer:b range:NSMakeRange(0, 256) value:0];
            [e endEncoding]; [after commit]; [after waitUntilCompleted];
            const double ms = (CACurrentMediaTime() - from) * 1000;
            const double gpu = (after.GPUStartTime - mark.GPUEndTime) * 1000;
            if (f == 0) first = gpu;
            if (f && f < frames - 1) { best = MIN(best, MAX(ms, 0)); all += ms; }
        } }
        uint32_t sum = 2166136261u; const uint8_t *p = b.contents;
        for (size_t i = 0; i < (size_t)w * h * 4; ++i) sum = (sum ^ p[i]) * 16777619u;
        printf("%-15s least %7.2f ms, mean %7.2f, first with everything %7.1f, pixels %08x\n", names[kind], best, all / MAX(frames - 2, 1), first, sum);
        if (c > 4) { NSString *file = [NSString stringWithFormat:@"%s/%d.raw", v[4], kind]; [[NSData dataWithBytes:p length:(size_t)w * h * 4] writeToFile:file atomically:NO]; }
        fflush(stdout);
    } }
} return 0; }

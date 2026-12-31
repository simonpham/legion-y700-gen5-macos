// tools/glass: how many of a program's pictures reach the glass? A window, a picture for every beat of the display (or as fast as it goes), each as much work for the
// graphics chip as asked for. It counts what it handed over, what macOS says it showed (presentedTime) and what our panel says it showed (its "shown" in the registry).
// glass [SECONDS [WIDTH HEIGHT [GPU_MS [beat|free|late|0.0 to 1.0]]]]     late: half a beat after the beat. A number: no drawables, the window's layer gets a finished surface as
// its contents, as Flutter does it, at that part of the way from the beat's last target to its next one (Flutter: 0.5); t0.5 the same with a drawable, so that
// macOS tells which were seen (not on the tablet, whose macOS never says when). Two in one beat, and the first is never seen.
// Build: clang++ -std=c++20 -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -framework AppKit -framework Metal -framework QuartzCore -framework IOKit -framework IOSurface -framework CoreVideo glass.mm -o glass
#import <AppKit/AppKit.h>
#import <IOKit/IOKitLib.h>
#import <IOSurface/IOSurface.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <atomic>
#include <mutex>
#include <sys/sysctl.h>
#include <vector>
static const char *kSource = "#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 p [[position]]; };\nvertex V v(uint i [[vertex_id]]) { V o; o.p = float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1); return o; }\n"
    "fragment float4 f(V in [[stage_in]], constant uint2 &n [[buffer(0)]]) { float x = in.p.x * 0.001; for (uint k = 0; k < n.x; ++k) x = fract(x * 1.37 + 0.11); return float4(x * 0.1 + float((n.y + uint(in.p.x) / 64) % 8) / 8, 0.3, 0.5, 1); }";
static double rate() { char s[256] = {}; size_t n = sizeof s - 1; if (sysctlbyname("debug.baldur_cpu_pictures", s, &n, nullptr, 0)) return 0; const char *at = strstr(s, "), "); return at ? atof(at + 3) : 0; }   // of our clock rule
static uint64_t shown() {                                        // our panel's count; 0 on any other Mac
    io_iterator_t all; uint64_t n = 0; if (IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, kIORegistryIterateRecursively, &all)) return 0;
    for (io_object_t o; !n && (o = IOIteratorNext(all)); IOObjectRelease(o)) if (CFTypeRef p = IORegistryEntryCreateCFProperty(o, CFSTR("BaldurPanel"), nullptr, 0)) {
        NSString *s = CFBridgingRelease(p); const NSRange r = [s rangeOfString:@" shown"]; if (r.location != NSNotFound) n = [[s substringToIndex:r.location] componentsSeparatedByString:@" "].lastObject.longLongValue; }
    IOObjectRelease(all); return n;
}
@interface Glass : NSObject
@property CAMetalLayer *layer; @property id<MTLCommandQueue> queue; @property id<MTLRenderPipelineState> state; @property uint32_t loops; @property uint32_t handed; @property dispatch_semaphore_t places; @property dispatch_queue_t late; @property bool lateOne; @property double part, target; @property NSMutableArray *surfaces, *textures; @property CALayer *plain; @property bool drawables;
@end
static std::mutex gLock; static std::vector<double> gShown; static std::atomic<uint32_t> gNever; static double gGpu; static uint32_t gDone;
@implementation Glass
- (void)picture { @autoreleasepool {
    id<CAMetalDrawable> d = [self.layer nextDrawable]; if (!d) return;
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = d.texture; p.colorAttachments[0].loadAction = MTLLoadActionClear;
    id<MTLCommandBuffer> c = [self.queue commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p]; const uint32_t n[2] = {self.loops, self.handed};
    [e setRenderPipelineState:self.state]; [e setFragmentBytes:n length:8 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    [d addPresentedHandler:^(id<MTLDrawable> x) { if (x.presentedTime > 0) { std::lock_guard<std::mutex> l(gLock); gShown.push_back(x.presentedTime); } else ++gNever; }];
    [c addCompletedHandler:^(id<MTLCommandBuffer> b) { std::lock_guard<std::mutex> l(gLock); gGpu += b.GPUEndTime - b.GPUStartTime; ++gDone; }];
    [c presentDrawable:d]; [c commit]; ++self.handed; } }
- (void)hang:(double)target since:(double)last { @autoreleasepool {
    if (self.drawables) { id<CAMetalDrawable> d = [self.layer nextDrawable]; if (!d) return; MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = d.texture; p.colorAttachments[0].loadAction = MTLLoadActionClear;
        id<MTLCommandBuffer> c = [self.queue commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p]; const uint32_t n[2] = {self.loops, self.handed};
        [e setRenderPipelineState:self.state]; [e setFragmentBytes:n length:8 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        [d addPresentedHandler:^(id<MTLDrawable> x) { if (x.presentedTime > 0) { std::lock_guard<std::mutex> l(gLock); gShown.push_back(x.presentedTime); } else ++gNever; }]; [c commit]; [c waitUntilScheduled];
        const double wait = last + (target - last) * self.part - CACurrentMediaTime(); if (last > 0 && wait > 0) usleep(useconds_t(wait * 1e6));
        dispatch_sync(dispatch_get_main_queue(), ^{ [CATransaction begin]; [d present]; [CATransaction commit]; [CATransaction flush]; }); ++self.handed; return; }
    const uint32_t i = self.handed % self.textures.count; id surface = self.surfaces[i]; MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = self.textures[i]; p.colorAttachments[0].loadAction = MTLLoadActionClear;
    id<MTLCommandBuffer> c = [self.queue commandBuffer]; id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p]; const uint32_t n[2] = {self.loops, self.handed};
    [e setRenderPipelineState:self.state]; [e setFragmentBytes:n length:8 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    [c addCompletedHandler:^(id<MTLCommandBuffer> b) { std::lock_guard<std::mutex> l(gLock); gGpu += b.GPUEndTime - b.GPUStartTime; ++gDone; }]; [c commit]; [c waitUntilScheduled];
    const double wait = last + (target - last) * self.part - CACurrentMediaTime(); if (last > 0 && wait > 0) usleep(useconds_t(wait * 1e6));
    dispatch_sync(dispatch_get_main_queue(), ^{ [CATransaction begin]; [CATransaction setDisableActions:YES]; self.plain.contents = surface; [CATransaction commit]; [CATransaction flush]; }); ++self.handed; } }
- (void)tick:(CADisplayLink *)link { if (self.plain || self.drawables) { const double target = link.targetTimestamp, last = self.target; self.target = target; dispatch_async(self.late, ^{ [self hang:target since:last]; }); } else if (self.lateOne) { const double half = link.duration / 2; dispatch_async(self.late, ^{ usleep(useconds_t(half * 1e6)); [self picture]; }); } else [self picture]; }
@end
int main(int argc, char **argv) { @autoreleasepool {
    const double seconds = argc > 1 ? atof(argv[1]) : 5; const int w = argc > 3 ? atoi(argv[2]) : 1368, h = argc > 3 ? atoi(argv[3]) : 717; const double ms = argc > 4 ? atof(argv[4]) : 1; NSString *how = argc > 5 ? @(argv[5]) : @"beat";
    [NSApplication sharedApplication]; NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(60, 60, w, h) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]; NSError *error = nil;
    Glass *g = [Glass new]; id<MTLDevice> d = MTLCreateSystemDefaultDevice(); g.queue = [d newCommandQueue]; id<MTLLibrary> l = [d newLibraryWithSource:@(kSource) options:nil error:&error];
    MTLRenderPipelineDescriptor *s = [MTLRenderPipelineDescriptor new]; s.vertexFunction = [l newFunctionWithName:@"v"]; s.fragmentFunction = [l newFunctionWithName:@"f"]; s.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    g.state = [d newRenderPipelineStateWithDescriptor:s error:&error]; if (!g.state) { printf("%s\n", error.description.UTF8String); return 1; }
    const double scale = window.backingScaleFactor; g.layer = [CAMetalLayer layer]; g.layer.device = d; g.layer.pixelFormat = MTLPixelFormatBGRA8Unorm; g.layer.framebufferOnly = YES; g.layer.contentsScale = scale; g.layer.drawableSize = CGSizeMake(w * scale, h * scale);
    window.contentView.wantsLayer = YES; window.contentView.layer = g.layer; [window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; g.late = dispatch_queue_create("late", nullptr); g.lateOne = [how isEqual:@"late"];
    if ([how hasPrefix:@"t"]) { g.part = [how substringFromIndex:1].doubleValue; g.drawables = true; g.layer.presentsWithTransaction = YES; }
    if (isdigit([how characterAtIndex:0])) { g.part = how.doubleValue; g.plain = [CALayer layer]; g.plain.contentsScale = scale; g.plain.opaque = YES; window.contentView.layer = g.plain; g.surfaces = [NSMutableArray array]; g.textures = [NSMutableArray array];
        for (int i = 0; i < 4; ++i) { const NSUInteger row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, size_t(w * scale) * 4); IOSurface *f = [[IOSurface alloc] initWithProperties:@{IOSurfacePropertyKeyWidth: @(int(w * scale)), IOSurfacePropertyKeyHeight: @(int(h * scale)),
                IOSurfacePropertyKeyBytesPerElement: @4, IOSurfacePropertyKeyBytesPerRow: @(row), IOSurfacePropertyKeyPixelFormat: @(kCVPixelFormatType_32BGRA)}];
            MTLTextureDescriptor *k = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:NSUInteger(int(w * scale)) height:NSUInteger(int(h * scale)) mipmapped:NO]; k.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            [g.surfaces addObject:f]; [g.textures addObject:[d newTextureWithDescriptor:k iosurface:(__bridge IOSurfaceRef)f plane:0]]; } }
    g.loops = 200;                                               // how much work is one millisecond? asked while the chip is awake
    MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:NSUInteger(w * scale) height:NSUInteger(h * scale) mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget; t.storageMode = MTLStorageModePrivate;
    id<MTLTexture> x = [d newTextureWithDescriptor:t]; double per = 0;
    for (int r = 0; r < 60; ++r) { MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = x; p.colorAttachments[0].loadAction = MTLLoadActionClear; id<MTLCommandBuffer> c = [g.queue commandBuffer];
        id<MTLRenderCommandEncoder> e = [c renderCommandEncoderWithDescriptor:p]; const uint32_t n[2] = {200, 0}; [e setRenderPipelineState:g.state]; [e setFragmentBytes:n length:8 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding]; [c commit]; [c waitUntilCompleted]; per = (c.GPUEndTime - c.GPUStartTime) * 1e3 / 200; }
    g.loops = std::max(1u, uint32_t(ms / per));
    CADisplayLink *link = [window displayLinkWithTarget:g selector:@selector(tick:)]; __block bool stop = false;
    if ([how isEqual:@"free"]) [NSThread detachNewThreadWithBlock:^{ while (!stop) [g picture]; }]; else [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
    { std::lock_guard<std::mutex> k(gLock); gShown.clear(); gGpu = 0; gDone = 0; } gNever = 0; const uint32_t from = g.handed; const uint64_t before = shown(); const double at = CACurrentMediaTime();
    double rates = 0; int looks = 0; while (CACurrentMediaTime() - at < seconds) { [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; if (CACurrentMediaTime() - at > 1.5) rates += rate(), ++looks; }
    const uint64_t after = shown(); const double took = CACurrentMediaTime() - at; const uint32_t handed = g.handed - from; stop = true; [link invalidate];
    std::lock_guard<std::mutex> k(gLock); std::sort(gShown.begin(), gShown.end()); size_t apart = gShown.empty() ? 0 : 1; const double beat = 1.0 / window.screen.maximumFramesPerSecond; std::vector<int> gaps(8);
    for (size_t i = 1; i < gShown.size(); ++i) { const double gap = gShown[i] - gShown[i - 1]; if (gap > beat / 2) ++apart; ++gaps[std::min<size_t>(7, size_t(gap / beat + 0.5))]; }
    printf("%s, %dx%d, %.1f ms of graphics each: handed over %.1f a second, macOS showed %.1f (%.1f of them a beat of their own), never %.1f, the panel %.1f, by its rate %.1f; beats between two: 0:%d 1:%d 2:%d 3:%d 4+:%d\n", how.UTF8String, int(w * scale), int(h * scale), gDone ? gGpu * 1e3 / gDone : 0,
           handed / took, gShown.size() / took, apart / took, gNever / took, (after - before) / took, looks ? rates / looks : 0, gaps[0], gaps[1], gaps[2], gaps[3], gaps[4] + gaps[5] + gaps[6] + gaps[7]);
    return 0; } }

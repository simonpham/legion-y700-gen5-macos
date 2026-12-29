// Pictures that a program reads right after the GPU was asked to draw them, in the ways that rely on IOSurfaceLock waiting for the GPU.
//   readback            Metal and CoreGraphics
//   readback web        the same with WebKit: canvases read at once and half a second later
// On a Mac nothing may be wrong. Build: clang++ -arch arm64e -mmacosx-version-min=26.0 -fobjc-arc -O1 readback.mm -framework Metal -framework Cocoa
//   -framework IOSurface -framework WebKit -framework QuartzCore -o readback
#import <Cocoa/Cocoa.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#import <WebKit/WebKit.h>
#include <mach/mach_time.h>

static double now() {return CACurrentMediaTime() * 1000;}
static uint32_t wanted(uint32_t x, uint32_t y, uint32_t round) {return (x * 7 + y * 13 + round * 31) & 255;}
static NSString *const kSource = @R"(
#include <metal_stdlib>
using namespace metal;
float4 colour(uint2 at, uint round, uint work) {
    float waste = 0; for (uint i = 0; i < work; ++i) waste += sin(float(i) + float(at.x));
    const float v = float((at.x * 7 + at.y * 13 + round * 31) & 255) / 255.0;
    return float4(v, v, waste > 1e9 ? 0.5 : v, 1);
}
kernel void fill(texture2d<float, access::write> out [[texture(0)]], constant uint2 &a [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {out.write(colour(at, a.x, a.y), at);}
vertex float4 corner(uint i [[vertex_id]]) {return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1);}
fragment float4 paint(float4 at [[position]], constant uint2 &a [[buffer(0)]]) {return colour(uint2(at.xy), a.x, a.y);}
)";

static IOSurfaceRef surface(size_t w, size_t h)
{
    return IOSurfaceCreate((__bridge CFDictionaryRef)@{(id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h), (id)kIOSurfaceBytesPerElement: @4,
        (id)kIOSurfaceBytesPerRow: @(IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, w * 4)), (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')});
}
static size_t wrongIn(IOSurfaceRef s, uint32_t round)
{
    size_t wrong = 0;
    const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(s);
    for (size_t y = 0; y < IOSurfaceGetHeight(s); ++y) for (size_t x = 0; x < IOSurfaceGetWidth(s); ++x) {
        const uint8_t *p = base + y * IOSurfaceGetBytesPerRow(s) + x * 4;
        wrong += p[0] != wanted(x, y, round) || p[1] != p[0] || p[2] != p[0];
    }
    return wrong;
}

static int metal()
{
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    NSError *e = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:kSource options:nil error:&e];
    if (!l) return printf("no program: %s\n", e.localizedDescription.UTF8String), 2;
    id<MTLComputePipelineState> fill = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@"fill"] error:&e];
    MTLRenderPipelineDescriptor *rd = [MTLRenderPipelineDescriptor new];
    rd.vertexFunction = [l newFunctionWithName:@"corner"], rd.fragmentFunction = [l newFunctionWithName:@"paint"], rd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> paint = [d newRenderPipelineStateWithDescriptor:rd error:&e];
    if (!fill || !paint) return printf("no pipeline: %s\n", e.localizedDescription.UTF8String), 2;
    id<MTLCommandQueue> q = [d newCommandQueue];
    NSArray *ways = @[@"waitUntilCompleted", @"waitUntilScheduled, lock", @"the same behind an empty buffer", @"scheduled handler, lock", @"handler of an empty buffer behind it", @"scheduled, lock to write"];
    size_t bad = 0;
    for (int render = 0; render < 2; ++render) for (NSArray *size in @[@[@640, @400], @[@1280, @800], @[@2560, @1600]]) {
        const uint32_t w = [size[0] unsignedIntValue], h = [size[1] unsignedIntValue];
        const uint32_t work = uint32_t(60.0 * 2560 * 1600 / w / h / 4);
        for (NSUInteger way = 0; way < ways.count; ++way) {
            size_t wrong = 0; int rounds = 0; double back = 0, done = 0;
            for (uint32_t round = 1; round <= 6; ++round) @autoreleasepool {
                IOSurfaceRef s = surface(w, h);
                MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
                td.usage = MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
                id<MTLTexture> t = [d newTextureWithDescriptor:td iosurface:s plane:0];
                id<MTLCommandBuffer> c = [q commandBuffer], empty = nil;
                uint32_t a[2] = {round, work};
                if (render) {
                    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor new];
                    p.colorAttachments[0].texture = t, p.colorAttachments[0].loadAction = MTLLoadActionClear, p.colorAttachments[0].storeAction = MTLStoreActionStore;
                    id<MTLRenderCommandEncoder> r = [c renderCommandEncoderWithDescriptor:p];
                    [r setRenderPipelineState:paint]; [r setFragmentBytes:a length:8 atIndex:0]; [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [r endEncoding];
                } else {
                    id<MTLComputeCommandEncoder> k = [c computeCommandEncoder];
                    [k setComputePipelineState:fill]; [k setTexture:t atIndex:0]; [k setBytes:a length:8 atIndex:0];
                    [k dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)]; [k endEncoding];
                }
                dispatch_semaphore_t sem = dispatch_semaphore_create(0);
                if (way == 2 || way == 4) empty = [q commandBuffer];
                __block size_t inHandler = 0;
                const auto look = ^(id<MTLCommandBuffer>) {IOSurfaceLock(s, kIOSurfaceLockReadOnly, nullptr); inHandler = wrongIn(s, round); IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, nullptr); dispatch_semaphore_signal(sem);};
                if (way == 3) [c addScheduledHandler:look];
                if (way == 4) [empty addScheduledHandler:look];
                const double from = now();
                [c commit]; [empty commit];
                if (way == 3 || way == 4) {
                    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
                    back += now() - from; wrong += inHandler;
                } else {
                    way == 0 ? [c waitUntilCompleted] : [(empty ?: c) waitUntilScheduled];
                    const IOSurfaceLockOptions how = way == 5 ? 0 : kIOSurfaceLockReadOnly;
                    IOSurfaceLock(s, how, nullptr);
                    back += now() - from;
                    wrong += wrongIn(s, round);
                    IOSurfaceUnlock(s, how, nullptr);
                }
                [c waitUntilCompleted];
                if (c.error) printf("the GPU failed: %s\n", c.error.localizedDescription.UTF8String), ++bad;
                done += (c.GPUEndTime - c.GPUStartTime) * 1000; ++rounds;
                CFRelease(s);
            }
            printf("%-7s %4ux%-4u %-38s %9zu pixels wrong   answer after %5.1f ms, the GPU worked %5.1f ms\n", render ? "render" : "compute", w, h, [ways[way] UTF8String], wrong, back / rounds, done / rounds);
            bad += wrong != 0;
        }
    }
    printf("metal: %zu of %lu ways wrong\n", bad, ways.count * 6);
    return bad != 0;
}

static NSString *const kPage = @R"(<body><script>
const wait = ms => new Promise(r => setTimeout(r, ms));
function paint(c, n) { const g = c.getContext('2d'), w = c.width, h = c.height;
  for (let i = 0; i < 400; ++i) { const f = g.createLinearGradient(0, 0, w, h); f.addColorStop(0, `hsl(${(i * 37 + n * 11) % 360} 80% 50%)`); f.addColorStop(1, `hsl(${(i * 91) % 360} 70% 40%)`);
    g.fillStyle = f; g.globalAlpha = .5; g.beginPath(); g.arc(w * ((i * 29 % 97) / 97), h * ((i * 53 % 89) / 89), h / 4, 0, 7); g.fill(); }
  g.globalAlpha = 1; g.fillStyle = 'rgb(12,200,34)'; g.fillRect(0, 0, w, 40); g.fillRect(0, h - 40, w, 40); }
async function pixels(src, w, h) { const i = new Image; i.src = src; await i.decode(); const c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d', {willReadFrequently: true}); g.drawImage(i, 0, 0); return g.getImageData(0, 0, w, h).data; }
const ways = {
  png: async c => pixels(c.toDataURL(), c.width, c.height), jpeg: async c => pixels(c.toDataURL('image/jpeg', 1), c.width, c.height),
  blob: async c => { const b = await new Promise(r => c.toBlob(r)); const u = URL.createObjectURL(b); const p = await pixels(u, c.width, c.height); URL.revokeObjectURL(u); return p; },
  data: async c => c.getContext('2d').getImageData(0, 0, c.width, c.height).data };
async function run() { const out = [];
  for (const [w, h, n] of [[640, 400, 12], [1600, 1000, 4]]) for (const way in ways) { let bad = 0, block = 0;
    for (let k = 0; k < n; ++k) { const c = document.createElement('canvas'); c.width = w; c.height = h; document.body.append(c); paint(c, k);
      const a = await ways[way](c); await wait(300); const b = await ways[way](c); let d = 0;
      for (let i = 0; i < a.length; ++i) if (Math.abs(a[i] - b[i]) > 2) ++d;
      const at = ((h - 20) * w + w / 2) * 4; if (Math.abs(a[at] - 12) > 6 || Math.abs(a[at + 1] - 200) > 6) ++block;
      if (d) ++bad; c.remove(); }
    out.push(`${way} ${w}x${h}: ${bad} of ${n} differ from later, ${block} without the last block`); }
  return out.join('\n'); }
</script>)";

static int web()
{
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(40, 40, 700, 500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    WKWebView *v = [[WKWebView alloc] initWithFrame:w.contentView.bounds];
    w.contentView = v;
    [w orderFrontRegardless];
    [v loadHTMLString:kPage baseURL:[NSURL URLWithString:@"http://localhost/"]];
    __block int code = -1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [v callAsyncJavaScript:@"return await run()" arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id r, NSError *e) {
            printf("%s\n", e ? e.description.UTF8String : [r UTF8String]);
            code = 0;
            if (e) code = 2;
            else for (NSString *line in [r componentsSeparatedByString:@"\n"]) if (![line containsString:@": 0 of"] || ![line containsString:@", 0 without"]) code = 1;
            printf("web: %s\n", code ? "WRONG" : "all right");
        }];
    });
    while (code < 0) @autoreleasepool {[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];}
    return code;
}

int main(int argc, char **argv) {@autoreleasepool {setvbuf(stdout, nullptr, _IOLBF, 0); return argc > 1 && !strcmp(argv[1], "web") ? web() : metal();}}

// tools/texspy: which textures and buffers does a program make while it runs, how often, how long does the driver take for one, and how long do commit and waitUntilScheduled take? A library to load into the program:
//   DYLD_INSERT_LIBRARIES=~/.y700/texspy.dylib PROGRAM         writes to stderr, or to the file in TEXSPY_OUT, every 5 s: the pictures a second and the longest
// gap between two (CAMetalLayer's nextDrawable; a program without that layer, as Flutter's, waits until scheduled once a picture), then a line for each kind with calls, ms for one, MB a second
// TEXSPY_BONJOUR=1: DNSServiceProcessResult returns at once while there is no reply yet (a game whose Bonjour plugin waits for it on the main thread stands still until
// somebody has answered macOS's question about the local network; the permission itself stays as it is).
// Build: clang -dynamiclib -O1 -fobjc-arc -arch arm64 -arch arm64e -mmacosx-version-min=12.0 -framework Foundation -framework Metal texspy.m -o texspy.dylib
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dns_sd.h>
#include <os/lock.h>
#include <poll.h>

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *gSeen;      // kind: calls, ms, bytes, longest ms
static FILE *gOut;
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static void note(NSString *kind, double ms, double bytes)
{
    os_unfair_lock_lock(&gLock);
    NSMutableArray *a = gSeen[kind];
    if (!a) gSeen[kind] = a = [@[@0, @0, @0, @0] mutableCopy];
    a[0] = @([a[0] doubleValue] + 1); a[1] = @([a[1] doubleValue] + ms); a[2] = @([a[2] doubleValue] + bytes); a[3] = @(MAX([a[3] doubleValue], ms));
    os_unfair_lock_unlock(&gLock);
}
static id (*gTexture)(id, SEL, MTLTextureDescriptor *);
static id newTexture(id self, SEL sel, MTLTextureDescriptor *d)
{
    const double from = now(); id t = gTexture(self, sel, d); const double ms = now() - from;
    static const char *const modes[] = {"shared", "managed", "private", "memoryless"};
    note([NSString stringWithFormat:@"texture %4lux%-4lu format %3lu, %lu samples, %lu levels, %lu layers, type %lu, usage %lu, %s", (unsigned long)d.width, (unsigned long)d.height, (unsigned long)d.pixelFormat,
          (unsigned long)d.sampleCount, (unsigned long)d.mipmapLevelCount, (unsigned long)d.arrayLength, (unsigned long)d.textureType, (unsigned long)d.usage, d.storageMode < 4 ? modes[d.storageMode] : "?"], ms,
         (double)[(id<MTLTexture>)t allocatedSize]);
    return t;
}
static id (*gBuffer)(id, SEL, NSUInteger, MTLResourceOptions);
static id newBuffer(id self, SEL sel, NSUInteger length, MTLResourceOptions o)
{
    const double from = now(); id b = gBuffer(self, sel, length, o); const double ms = now() - from;
    NSUInteger size = 1; while (size < length) size <<= 1;
    note([NSString stringWithFormat:@"buffer up to %lu KB, options %lu", (unsigned long)(size >> 10), (unsigned long)o], ms, (double)length);
    return b;
}
static double gLast, gGap; static unsigned gPictures; static bool gLayer;
static void picture(double at) { os_unfair_lock_lock(&gLock); if (gLast > 0 && at - gLast > gGap) gGap = at - gLast; gLast = at; ++gPictures; os_unfair_lock_unlock(&gLock); }
static id (*gDrawable)(id, SEL);
static id drawable(id self, SEL sel) { const double from = now(); id d = gDrawable(self, sel); const double at = now(); gLayer = true; note(@"nextDrawable", at - from, 0); picture(at); return d; }
static void (*gCommit)(id, SEL); static void commit(id self, SEL sel) { const double from = now(); gCommit(self, sel); note(@"commit", now() - from, 0); }
static void (*gScheduled)(id, SEL); static void scheduled(id self, SEL sel) { const double from = now(); gScheduled(self, sel); const double at = now(); note(@"waitUntilScheduled", at - from, 0); if (!gLayer) picture(at); }
static void tell(void)
{
    static double since; const double at = now();
    os_unfair_lock_lock(&gLock); const unsigned pictures = gPictures; const double gap = gGap; gPictures = 0; gGap = 0; os_unfair_lock_unlock(&gLock);
    os_unfair_lock_lock(&gLock); NSDictionary *seen = gSeen; gSeen = [NSMutableDictionary dictionary]; os_unfair_lock_unlock(&gLock);
    NSArray *kinds = [seen keysSortedByValueUsingComparator:^(NSArray *a, NSArray *b) { return [b[1] compare:a[1]]; }];
    double ms = 0; for (NSArray *a in seen.allValues) ms += [a[1] doubleValue];
    fprintf(gOut, "== texspy: 5 s, %.0f ms of them in %lu kinds of calls\n", ms, (unsigned long)seen.count);
    fprintf(gOut, "%.1f frames/s, longest gap %.1f ms\n", since > 0 ? pictures * 1000 / (at - since) : pictures / 5.0, gap); since = at;
    NSUInteger n = 0; for (NSString *k in kinds) { NSArray *a = seen[k]; if (++n > 24) break;
        fprintf(gOut, "%7.1f ms  %5.0f calls  %6.3f ms each, %6.2f at most  %7.1f MB/s  %s\n", [a[1] doubleValue], [a[0] doubleValue], [a[1] doubleValue] / [a[0] doubleValue], [a[3] doubleValue], [a[2] doubleValue] / 5e6, k.UTF8String); }
    fflush(gOut);
}
static void take(Class c, SEL sel, IMP mine, IMP *theirs) { Method m = class_getInstanceMethod(c, sel); if (m) *theirs = method_setImplementation(m, mine); }
__attribute__((constructor)) static void begin(void)
{
    @autoreleasepool {
        const char *path = getenv("TEXSPY_OUT"); gOut = path ? fopen(path, "w") : NULL; if (!gOut) gOut = stderr;
        gSeen = [NSMutableDictionary dictionary]; Class layer = NSClassFromString(@"CAMetalLayer"); if (layer) take(layer, @selector(nextDrawable), (IMP)drawable, (IMP *)&gDrawable);
        id<MTLDevice> d = MTLCreateSystemDefaultDevice(); if (!d) return;
        take(object_getClass(d), @selector(newTextureWithDescriptor:), (IMP)newTexture, (IMP *)&gTexture);
        take(object_getClass(d), @selector(newBufferWithLength:options:), (IMP)newBuffer, (IMP *)&gBuffer);
        id<MTLCommandBuffer> cb = [[d newCommandQueue] commandBuffer];
        take(object_getClass(cb), @selector(commit), (IMP)commit, (IMP *)&gCommit);
        take(object_getClass(cb), @selector(waitUntilScheduled), (IMP)scheduled, (IMP *)&gScheduled);
        static dispatch_source_t timer; timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC, 0); dispatch_source_set_event_handler(timer, ^{ tell(); }); dispatch_resume(timer);
    }
}
static DNSServiceErrorType nowait(DNSServiceRef ref)
{
    struct pollfd p = {DNSServiceRefSockFD(ref), POLLIN, 0};
    if (getenv("TEXSPY_BONJOUR") && poll(&p, 1, 0) <= 0) return kDNSServiceErr_NoError;
    return DNSServiceProcessResult(ref);
}
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *mine, *theirs; } gInterpose = {(const void *)nowait, (const void *)DNSServiceProcessResult};

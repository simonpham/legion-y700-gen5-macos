// tools/texspy: which textures and buffers does a program make while it runs, how often, how long does the driver take for one, and how long do commit and waitUntilScheduled take? A library to load into the program:
//   DYLD_INSERT_LIBRARIES=~/.y700/texspy.dylib PROGRAM         writes to stderr, or to the file in TEXSPY_OUT, every 5 s: the pictures a second and the longest
// gap between two (CAMetalLayer's nextDrawable; a program without that layer, as Flutter's, waits until scheduled once a picture), then a line for each kind with calls, ms for one, MB a second
// TEXSPY_THREADS=1: also the threads that work, with their priorities and the cores they were seen on, and the last 48 gaps in ms.
// TEXSPY_TRACE=1: a timeline of 120 ms: hand-ins, waits, and when the graphics chip worked on each job.
// TEXSPY_BEAT=1: when in the display's beat the pictures are hung into the window, and how many of them macOS never shows because the next one came too soon.
// TEXSPY_BONJOUR=1: DNSServiceProcessResult returns at once while there is no reply yet (a game whose Bonjour plugin waits for it on the main thread stands still until
// somebody has answered macOS's question about the local network; the permission itself stays as it is).
// Build: clang -dynamiclib -O1 -fobjc-arc -arch arm64 -arch arm64e -mmacosx-version-min=14.0 -framework Foundation -framework Metal -framework QuartzCore -framework IOSurface texspy.m -o texspy.dylib
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <dns_sd.h>
#include <os/lock.h>
#include <poll.h>
#include <mach/mach.h>
#include <pthread.h>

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
// Where the threads run and how high their priority is: which cores they were seen on at our calls, and what the kernel says about each every 5 s.
#define THREADS 64
static struct { uint64_t id; unsigned on[16]; double busy; } gThreads[THREADS];
static void seen(void)
{
    uint64_t id = 0; size_t cpu = 0; pthread_threadid_np(NULL, &id); if (pthread_cpu_number_np(&cpu)) return;
    os_unfair_lock_lock(&gLock);
    for (int i = 0; i < THREADS; ++i) if (!gThreads[i].id || gThreads[i].id == id) { gThreads[i].id = id; ++gThreads[i].on[cpu & 15]; break; }
    os_unfair_lock_unlock(&gLock);
}
static void threads(double ms)
{
    thread_act_array_t all; mach_msg_type_number_t n = 0;
    if (task_threads(mach_task_self(), &all, &n)) return;
    static struct { uint64_t id; uint64_t ns; } before[256]; static unsigned known;
    typeof(before[0]) next[256]; unsigned k = 0;
    for (mach_msg_type_number_t i = 0; i < n; ++i) {
        thread_identifier_info_data_t who; thread_extended_info_data_t x; mach_msg_type_number_t a = THREAD_IDENTIFIER_INFO_COUNT, b = THREAD_EXTENDED_INFO_COUNT;
        if (!thread_info(all[i], THREAD_IDENTIFIER_INFO, (thread_info_t)&who, &a) && !thread_info(all[i], THREAD_EXTENDED_INFO, (thread_info_t)&x, &b) && k < 256) {
            const uint64_t ns = x.pth_user_time + x.pth_system_time; uint64_t was = ns;
            for (unsigned j = 0; j < known; ++j) if (before[j].id == who.thread_id) was = before[j].ns;
            next[k].id = who.thread_id; next[k++].ns = ns;
            const double share = (ns - was) / 1e4 / ms;
            if (share >= 1) {
                fprintf(gOut, "  thread %5.1f %%  priority %2d now %2d policy %d  %-34.34s", share, x.pth_priority, x.pth_curpri, x.pth_policy, x.pth_name[0] ? x.pth_name : i ? "?" : "main");
                os_unfair_lock_lock(&gLock);
                for (int t = 0; t < THREADS; ++t) if (gThreads[t].id == who.thread_id) { fprintf(gOut, " seen on:"); for (int c = 0; c < 8; ++c) fprintf(gOut, " %s%u", c == 6 ? "| big: " : "", gThreads[t].on[c]); }
                os_unfair_lock_unlock(&gLock); fputc('\n', gOut);
            }
        }
        mach_port_deallocate(mach_task_self(), all[i]);
    }
    vm_deallocate(mach_task_self(), (vm_address_t)all, n * sizeof *all); memcpy(before, next, sizeof next); known = k;
    os_unfair_lock_lock(&gLock); memset(gThreads, 0, sizeof gThreads); os_unfair_lock_unlock(&gLock);
}
// TEXSPY_TRACE=1: what happened when, for the last 120 ms before a report: hand-ins, waits, and when the graphics chip began and ended each job.
static struct { double at, ms; const char *what; uint64_t thread; long job; } gTrace[4096]; static unsigned gTraced; static bool gTracing; static long gJob;
static void trace(const char *what, double from, double ms, long job)
{
    if (!gTracing) return;
    uint64_t id = 0; pthread_threadid_np(NULL, &id);
    os_unfair_lock_lock(&gLock); const unsigned n = gTraced++ % 4096; gTrace[n].at = from; gTrace[n].ms = ms; gTrace[n].what = what; gTrace[n].thread = id; gTrace[n].job = job; os_unfair_lock_unlock(&gLock);
}
static int byTime(const void *a, const void *b) { const double x = ((const typeof(gTrace[0]) *)a)->at, y = ((const typeof(gTrace[0]) *)b)->at; return x < y ? -1 : x > y; }
static void tellTrace(double at)
{
    static typeof(gTrace[0]) copy[4096];
    os_unfair_lock_lock(&gLock); memcpy(copy, gTrace, sizeof copy); const unsigned n = gTraced < 4096 ? gTraced : 4096; os_unfair_lock_unlock(&gLock);
    qsort(copy, n, sizeof copy[0], byTime);
    for (unsigned i = 0; i < n; ++i) if (copy[i].at > at - 170 && copy[i].at < at - 50)
        fprintf(gOut, "  trace %7.2f  %6.2f ms  %-22s job %ld  thread %llu\n", copy[i].at - at + 170, copy[i].ms, copy[i].what, copy[i].job, copy[i].thread);
}
static id (*gBuffer)(id, SEL, NSUInteger, MTLResourceOptions);
static id newBuffer(id self, SEL sel, NSUInteger length, MTLResourceOptions o)
{
    const double from = now(); id b = gBuffer(self, sel, length, o); const double ms = now() - from;
    seen();
    NSUInteger size = 1; while (size < length) size <<= 1;
    note([NSString stringWithFormat:@"buffer up to %lu KB, options %lu", (unsigned long)(size >> 10), (unsigned long)o], ms, (double)length);
    return b;
}
static double gGaps[48]; static unsigned gGapAt;
static double gLast, gGap; static unsigned gPictures; static bool gLayer;
static void picture(double at) { os_unfair_lock_lock(&gLock); if (gLast > 0) { gGaps[gGapAt++ % 48] = at - gLast; if (at - gLast > gGap) gGap = at - gLast; } gLast = at; ++gPictures; os_unfair_lock_unlock(&gLock); }
@interface NSObject (TexspyScreen) - (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector; + (id)mainScreen; @end
static id (*gDrawable)(id, SEL);
static id drawable(id self, SEL sel) { const double from = now(); id d = gDrawable(self, sel); const double at = now(); gLayer = true; note(@"nextDrawable", at - from, 0); picture(at); return d; }
static void (*gCommit)(id, SEL);
static void commit(id self, SEL sel)
{
    const long job = gTracing ? __atomic_add_fetch(&gJob, 1, __ATOMIC_RELAXED) : 0;
    if (gTracing) {
        objc_setAssociatedObject(self, &gJob, @(job), OBJC_ASSOCIATION_RETAIN);
        [(id<MTLCommandBuffer>)self addScheduledHandler:^(id<MTLCommandBuffer> b) { trace("is scheduled", now(), 0, job); }];
        [(id<MTLCommandBuffer>)self addCompletedHandler:^(id<MTLCommandBuffer> b) { trace("told: done", now(), 0, job); trace("GPU works", b.GPUStartTime * 1000, (b.GPUEndTime - b.GPUStartTime) * 1000, job); }];
    }
    const double from = now(); gCommit(self, sel); const double ms = now() - from; note(@"commit", ms, 0); trace("commit", from, ms, job);
}
static void (*gScheduled)(id, SEL); static void scheduled(id self, SEL sel) { const double from = now(); gScheduled(self, sel); seen(); const double at = now(); trace("waitUntilScheduled", from, at - from, [objc_getAssociatedObject(self, &gJob) longValue]); note(@"waitUntilScheduled", at - from, 0); if (!gLayer) picture(at); }
static void (*gContents)(id, SEL, id); static void contents(id self, SEL sel, id what) { const double from = now(); gContents(self, sel, what); trace("layer gets a picture", from, now() - from, 0); }
// TEXSPY_BEAT=1: when in the display's beat a program hangs a finished picture into its window (layer.contents, as Flutter does). macOS picks the windows up once a beat; of
// two pictures that came before it the first is never seen. The beat goes from one target of a display link to the next one.
static bool gBeats; static double gHung[4096]; static struct { const void *layer; unsigned w, h; } gHungOn[4096]; static unsigned gHungAt; static double gTarget, gBeat;
static void (*gBeatContents)(id, SEL, id);
static void beatContents(id self, SEL sel, id contents)
{
    gBeatContents(self, sel, contents);
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == IOSurfaceGetTypeID() && IOSurfaceGetWidth((__bridge IOSurfaceRef)contents) > 1000) { os_unfair_lock_lock(&gLock); if (gHungAt < 4096) { gHungOn[gHungAt].layer = (__bridge void *)self; gHungOn[gHungAt].w = (unsigned)IOSurfaceGetWidth((__bridge IOSurfaceRef)contents); gHungOn[gHungAt].h = (unsigned)IOSurfaceGetHeight((__bridge IOSurfaceRef)contents); gHung[gHungAt++] = now(); } os_unfair_lock_unlock(&gLock); }
}
@interface TexspyBeat : NSObject @end
@implementation TexspyBeat
- (void)tick:(CADisplayLink *)link { os_unfair_lock_lock(&gLock); gTarget = link.targetTimestamp * 1e3; gBeat = link.duration * 1e3; os_unfair_lock_unlock(&gLock); }
@end
static void tellBeat(void)
{
    static double at[4096]; static __typeof(gHungOn) on; os_unfair_lock_lock(&gLock); const unsigned n = gHungAt; memcpy(at, gHung, n * sizeof *at); memcpy(on, gHungOn, sizeof on); gHungAt = 0; const double target = gTarget, beat = gBeat; os_unfair_lock_unlock(&gLock);
    if (!n || !beat) return;
    unsigned tenth[10] = {0}, twice[10] = {0};                   // twice[p]: how many are never seen if macOS picks up at p tenths of the beat
    for (unsigned i = 0; i < n; ++i) { double part = fmod((at[i] - target) / beat, 1); if (part < 0) ++part; ++tenth[(int)(part * 10) % 10]; }
    for (unsigned c = 0; c < 10; ++c) for (unsigned i = 1; i < n; ++i) if (floor((at[i] - target) / beat - c / 10.0) == floor((at[i - 1] - target) / beat - c / 10.0)) ++twice[c];
    fprintf(gOut, "  %u pictures hung in, beat %.2f ms; tenths of the beat:", n, beat); for (unsigned i = 0; i < 10; ++i) fprintf(gOut, " %u", tenth[i]);
    fprintf(gOut, "; never seen if picked up at .0 to .9:"); for (unsigned i = 0; i < 10; ++i) fprintf(gOut, " %u", twice[i]); fputc('\n', gOut);
    const void *known[8] = {0}; fprintf(gOut, "  one after the other, layer:beat:"); for (unsigned i = 0; i < n && i < 60; ++i) { unsigned k = 0; while (k < 7 && known[k] && known[k] != on[i].layer) ++k; if (!known[k]) { known[k] = on[i].layer; fprintf(gOut, " (%c is %ux%u)", 'a' + k, on[i].w, on[i].h); }
        fprintf(gOut, " %c%.2f", 'a' + k, (at[i] - at[0]) / beat); } fputc('\n', gOut);
}
static void tell(void)
{
    static double since; const double at = now();
    os_unfair_lock_lock(&gLock); const unsigned pictures = gPictures; const double gap = gGap; gPictures = 0; gGap = 0; os_unfair_lock_unlock(&gLock);
    os_unfair_lock_lock(&gLock); NSDictionary *seen = gSeen; gSeen = [NSMutableDictionary dictionary]; os_unfair_lock_unlock(&gLock);
    NSArray *kinds = [seen keysSortedByValueUsingComparator:^(NSArray *a, NSArray *b) { return [b[1] compare:a[1]]; }];
    double ms = 0; for (NSArray *a in seen.allValues) ms += [a[1] doubleValue];
    fprintf(gOut, "== texspy: 5 s, %.0f ms of them in %lu kinds of calls\n", ms, (unsigned long)seen.count);
    fprintf(gOut, "%.1f frames/s, longest gap %.1f ms\n", since > 0 ? pictures * 1000 / (at - since) : pictures / 5.0, gap);
    if (getenv("TEXSPY_THREADS")) { if (since > 0) threads(at - since); fprintf(gOut, "  gaps:"); for (unsigned i = 0; i < 48; ++i) fprintf(gOut, " %.0f", gGaps[(gGapAt + i) % 48]); fputc('\n', gOut); }
    if (gTracing) tellTrace(at);
    if (gBeats) tellBeat();
    since = at;
    NSUInteger n = 0; for (NSString *k in kinds) { NSArray *a = seen[k]; if (++n > 24) break;
        fprintf(gOut, "%7.1f ms  %5.0f calls  %6.3f ms each, %6.2f at most  %7.1f MB/s  %s\n", [a[1] doubleValue], [a[0] doubleValue], [a[1] doubleValue] / [a[0] doubleValue], [a[3] doubleValue], [a[2] doubleValue] / 5e6, k.UTF8String); }
    fflush(gOut);
}
static void take(Class c, SEL sel, IMP mine, IMP *theirs) { Method m = class_getInstanceMethod(c, sel); if (m) *theirs = method_setImplementation(m, mine); }
__attribute__((constructor)) static void begin(void)
{
    @autoreleasepool {
        gTracing = getenv("TEXSPY_TRACE") != NULL;
        if (gTracing && objc_getClass("CALayer")) take(objc_getClass("CALayer"), sel_registerName("setContents:"), (IMP)contents, (IMP *)&gContents);
        gBeats = getenv("TEXSPY_BEAT") != NULL;
        if (gBeats && objc_getClass("CALayer")) {
            take(objc_getClass("CALayer"), sel_registerName("setContents:"), (IMP)beatContents, (IMP *)&gBeatContents);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ static TexspyBeat *b; b = [TexspyBeat new]; CADisplayLink *l = [[(id)objc_getClass("NSScreen") mainScreen] displayLinkWithTarget:b selector:@selector(tick:)];
                [l addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes]; });
        }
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

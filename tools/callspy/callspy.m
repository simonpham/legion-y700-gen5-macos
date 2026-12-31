// tools/callspy: what a program tells Metal, call by call: textures and buffers made and freed, encoders, bindings, dispatches, draws, barriers, fences, commits, waits.
//   DYLD_INSERT_LIBRARIES=~/.y700/callspy.dylib PROGRAM        writes to stderr, or to the file in CALLSPY_OUT
// CALLSPY_AFTER_COMMIT=5: waits 5 ms after every commit; =-1: until the work is done. An error that goes away with it is one of order.
// CALLSPY_PICTURES=DIR: after every commit waits for the work and writes each texture a shader may write (not those in a heap: they share memory) and each buffer
//   of up to 4 KiB, into DIR (C2-T9-146x146-f115.bin, C2-B5.bin): two chips can then be compared step by step.
// Objects get short names (T3 a texture, B1 a buffer, C2 a command buffer, P5 a pipeline, H1 a heap); a line begins with the ms since the start and the thread.
// Build: clang -dynamiclib -O1 -fno-objc-arc -arch arm64 -arch arm64e -mmacosx-version-min=14.0 -framework Foundation -framework Metal callspy.m -o callspy.dylib
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <unistd.h>

static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER; static FILE *gOut; static uint64_t gStart; static NSMapTable *gNames;   // plain addresses, they keep nothing alive
#define P(o) ((const void *)(o))
static int gCount[128], gAfter; static __thread int gQuiet; static const char *gDir; static NSMutableArray *gUsed;
static void say(const char *f, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *f, ...) {
    if (gQuiet) return; char s[600]; va_list a; va_start(a, f); vsnprintf(s, sizeof s, f, a); va_end(a); uint64_t t = 0; pthread_threadid_np(NULL, &t);
    pthread_mutex_lock(&gLock); fprintf(gOut, "%9.3f %4llu %s\n", (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - gStart) / 1e6, t % 10000, s); fflush(gOut); pthread_mutex_unlock(&gLock);
}
static const char *called(const void *o) { if (!o) return "-"; pthread_mutex_lock(&gLock); const char *n = NSMapGet(gNames, o); pthread_mutex_unlock(&gLock); return n ? n : "?"; }
static const char *name(const void *o, char kind) { if (!o) return "-"; char *n; asprintf(&n, "%c%d", kind, ++gCount[(int)kind]); pthread_mutex_lock(&gLock); NSMapInsert(gNames, o, n); pthread_mutex_unlock(&gLock); return n; }   // names are never freed: a log, not a leak that matters
// Replaces a method once; `make` gets the old one and returns the block that takes its place.
static void hook(Class c, SEL s, id (^make)(IMP old)) {
    static NSMutableSet *done; if (!done) done = [NSMutableSet new]; Method m = class_getInstanceMethod(c, s); if (!m) return;
    while (class_getSuperclass(c) && class_getInstanceMethod(class_getSuperclass(c), s) == m) c = class_getSuperclass(c);
    NSString *k = [NSString stringWithFormat:@"%s %s", class_getName(c), sel_getName(s)]; @synchronized (done) { if ([done containsObject:k]) return; [done addObject:k]; } method_setImplementation(m, imp_implementationWithBlock(make(method_getImplementation(m))));
}
static void used(id o) { if (gDir && o) @synchronized (gUsed) { if (![gUsed containsObject:o]) [gUsed addObject:o]; } }
static void put(const char *cb, const void *b, size_t n, NSString *what) { NSString *f = [NSString stringWithFormat:@"%s/%s-%@.bin", gDir, cb, what]; [[NSData dataWithBytes:b length:n] writeToFile:f atomically:NO]; }
// Everything the encoders of this command buffer were given, as it is after the work. The chip itself copies the textures at the buffer's end: the
// program may give their memory back as soon as the work is done (Core Image does).
static NSArray *pictures(id<MTLCommandBuffer> cb) {
    NSArray *all; @synchronized (gUsed) { all = [[gUsed copy] autorelease]; [gUsed removeAllObjects]; } NSMutableArray *r = [NSMutableArray array]; gQuiet = 1; id<MTLBlitCommandEncoder> k = nil;
    for (id o in all) {
        if ([o conformsToProtocol:@protocol(MTLBuffer)]) { id<MTLBuffer> b = o; if (b.storageMode != MTLStorageModePrivate && b.length <= 4096) [r addObject:@[[NSString stringWithUTF8String:called(P(b))], b]]; continue; }
        id<MTLTexture> t = o; const NSUInteger f = t.pixelFormat, z = f == 115 ? 8 : f == 125 ? 16 : f == 70 || f == 80 || f == 55 || f == 90 || f == 92 || f == 105 ? 4 : f == 25 || f == 30 ? 2 : f == 10 ? 1 : 0;
        if (!z || !(t.usage & 2) || t.textureType != MTLTextureType2D || t.heap) continue; const NSUInteger row = (t.width * z + 255) & ~255ul;
        id<MTLBuffer> b = [[cb.device newBufferWithLength:row * t.height options:0] autorelease]; if (!k) k = [cb blitCommandEncoder];
        [k copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(t.width, t.height, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * t.height];
        [r addObject:@[[NSString stringWithFormat:@"%s-%lux%lu-f%lu", called(P(t)), t.width, t.height, (unsigned long)f], b, @(t.width * z), @(row)]];
    }
    [k endEncoding]; gQuiet = 0; return r;
}
static void keep(const char *cb, NSArray *r) {
    for (NSArray *e in r) { id<MTLBuffer> b = e[1]; if (e.count == 2) { put(cb, b.contents, b.length, e[0]); continue; } const size_t w = [e[2] unsignedLongValue], row = [e[3] unsignedLongValue]; NSMutableData *d = [NSMutableData data]; for (size_t y = 0; y < b.length / row; ++y) [d appendBytes:(char *)b.contents + y * row length:w]; put(cb, d.bytes, d.length, e[0]); }
}
static void texture(id t, NSString *how) {
    if (!t) { say("texture REFUSED %s", how.UTF8String); return; } id<MTLTexture> x = t; const char *n = name(P(t), 'T');
    say("%s = texture %lux%lu%s format %lu usage %lu storage %lu levels %lu %s", n, x.width, x.height, x.arrayLength > 1 || x.depth > 1 ? "xN" : "", (unsigned long)x.pixelFormat, (unsigned long)x.usage, (unsigned long)x.storageMode, x.mipmapLevelCount, how.UTF8String); Class c = object_getClass(t);
    hook(c, @selector(setPurgeableState:), ^id(IMP o) { return (id)Block_copy(^NSUInteger(id s, NSUInteger p) { NSUInteger r = ((NSUInteger (*)(id, SEL, NSUInteger))o)(s, @selector(setPurgeableState:), p); say("%s setPurgeableState %lu, was %lu", called(P(s)), p, r); return r; }); });
    hook(c, @selector(makeAliasable), ^id(IMP o) { return (id)Block_copy(^(id s) { say("%s makeAliasable", called(P(s))); ((void (*)(id, SEL))o)(s, @selector(makeAliasable)); }); });
    hook(c, @selector(newTextureViewWithPixelFormat:), ^id(IMP o) { return (id)Block_copy(^id(id s, NSUInteger f) { id r = ((id (*)(id, SEL, NSUInteger))o)(s, @selector(newTextureViewWithPixelFormat:), f); texture(r, [NSString stringWithFormat:@"a view of %s", called(P(s))]); return r; }); });
    hook(c, @selector(dealloc), ^id(IMP o) { return (id)Block_copy(^(__unsafe_unretained id s) { const char *q = called(P(s)); if (q[0] != '?') say("%s freed", q); ((void (*)(id, SEL))o)(s, @selector(dealloc)); }); });
    hook(c, @selector(replaceRegion:mipmapLevel:withBytes:bytesPerRow:), ^id(IMP o) { return (id)Block_copy(^(id s, MTLRegion r, NSUInteger l, const void *b, NSUInteger p) { say("%s replaceRegion %lu,%lu %lux%lu", called(P(s)), r.origin.x, r.origin.y, r.size.width, r.size.height); ((void (*)(id, SEL, MTLRegion, NSUInteger, const void *, NSUInteger))o)(s, @selector(replaceRegion:mipmapLevel:withBytes:bytesPerRow:), r, l, b, p); }); });
    hook(c, @selector(getBytes:bytesPerRow:fromRegion:mipmapLevel:), ^id(IMP o) { return (id)Block_copy(^(id s, void *b, NSUInteger p, MTLRegion r, NSUInteger l) { say("%s getBytes %lux%lu", called(P(s)), r.size.width, r.size.height); ((void (*)(id, SEL, void *, NSUInteger, MTLRegion, NSUInteger))o)(s, @selector(getBytes:bytesPerRow:fromRegion:mipmapLevel:), b, p, r, l); }); });
}
static const char *words(const void *b, size_t l) {                      // up to 48 numbers of 32 bits, in hexadecimal
    static __thread char t[480]; size_t n = 0; t[0] = 0; for (size_t i = 0; b && i + 4 <= l && i < 192; i += 4) { uint32_t w; memcpy(&w, (const char *)b + i, 4); n += snprintf(t + n, sizeof t - n, " %x", w); }
    if (b && l < 4) for (size_t i = 0; i < l; ++i) n += snprintf(t + n, sizeof t - n, " %02x", ((const uint8_t *)b)[i]); return t;
}
#define VOID0(c, sel, text) hook(c, @selector(sel), ^id(IMP o) { return (id)Block_copy(^(id s) { say("  " text); ((void (*)(id, SEL))o)(s, @selector(sel)); }); })
static void encoder(id e, NSString *kind) {
    if (!e) return; say("%s", kind.UTF8String); Class c = object_getClass(e);
    VOID0(c, endEncoding, "end");
    for (NSString *n in @[@"setTexture:atIndex:", @"setFragmentTexture:atIndex:", @"setVertexTexture:atIndex:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, id t, NSUInteger i) { used(t); say("  %s %lu = %s", [n substringToIndex:[n rangeOfString:@":"].location].UTF8String, i, called(P(t))); ((void (*)(id, SEL, id, NSUInteger))o)(s, q, t, i); }); }); }
    for (NSString *n in @[@"setTextures:withRange:", @"setFragmentTextures:withRange:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, const id *t, NSRange r) { NSMutableString *l = [NSMutableString string]; for (NSUInteger i = 0; i < r.length; ++i) [l appendFormat:@" %lu=%s", r.location + i, called(P(t[i]))]; say("  textures%s", l.UTF8String); ((void (*)(id, SEL, const id *, NSRange))o)(s, q, t, r); }); }); }
    for (NSString *n in @[@"setBuffer:offset:atIndex:", @"setFragmentBuffer:offset:atIndex:", @"setVertexBuffer:offset:atIndex:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, id b, NSUInteger f, NSUInteger i) { used(b); say("  %s %lu = %s + %lu", [n substringToIndex:[n rangeOfString:@":"].location].UTF8String, i, called(P(b)), f); ((void (*)(id, SEL, id, NSUInteger, NSUInteger))o)(s, q, b, f, i); }); }); }
    for (NSString *n in @[@"setBytes:length:atIndex:", @"setFragmentBytes:length:atIndex:", @"setVertexBytes:length:atIndex:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, const void *b, NSUInteger l, NSUInteger i) { say("  %s %lu =%s", [n componentsSeparatedByString:@":"][0].UTF8String, i, words(b, l)); ((void (*)(id, SEL, const void *, NSUInteger, NSUInteger))o)(s, q, b, l, i); }); }); }
    hook(c, @selector(setThreadgroupMemoryLength:atIndex:), ^id(IMP o) { return (id)Block_copy(^(id s, NSUInteger l, NSUInteger i) { say("  group memory %lu = %lu bytes", i, l); ((void (*)(id, SEL, NSUInteger, NSUInteger))o)(s, @selector(setThreadgroupMemoryLength:atIndex:), l, i); }); });
    hook(c, @selector(setComputePipelineState:), ^id(IMP o) { return (id)Block_copy(^(id s, id p) { say("  pipeline %s", [[p label] UTF8String] ?: "without a name"); ((void (*)(id, SEL, id))o)(s, @selector(setComputePipelineState:), p); }); });
    hook(c, @selector(setRenderPipelineState:), ^id(IMP o) { return (id)Block_copy(^(id s, id p) { say("  pipeline %s", [[p label] UTF8String] ?: "without a name"); ((void (*)(id, SEL, id))o)(s, @selector(setRenderPipelineState:), p); }); });
    for (NSString *n in @[@"dispatchThreads:threadsPerThreadgroup:", @"dispatchThreadgroups:threadsPerThreadgroup:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, MTLSize a, MTLSize b) { say("  %s %lux%lux%lu by %lux%lux%lu", [n hasPrefix:@"dispatchThreads:"] ? "threads" : "groups", a.width, a.height, a.depth, b.width, b.height, b.depth); ((void (*)(id, SEL, MTLSize, MTLSize))o)(s, q, a, b); }); }); }
    hook(c, @selector(drawPrimitives:vertexStart:vertexCount:), ^id(IMP o) { return (id)Block_copy(^(id s, NSUInteger p, NSUInteger a, NSUInteger n) { say("  draw %lu vertices", n); ((void (*)(id, SEL, NSUInteger, NSUInteger, NSUInteger))o)(s, @selector(drawPrimitives:vertexStart:vertexCount:), p, a, n); }); });
    hook(c, @selector(memoryBarrierWithScope:), ^id(IMP o) { return (id)Block_copy(^(id s, NSUInteger p) { say("  barrier, scope %lu", p); ((void (*)(id, SEL, NSUInteger))o)(s, @selector(memoryBarrierWithScope:), p); }); });
    hook(c, @selector(memoryBarrierWithResources:count:), ^id(IMP o) { return (id)Block_copy(^(id s, const id *r, NSUInteger n) { NSMutableString *l = [NSMutableString string]; for (NSUInteger i = 0; i < n; ++i) [l appendFormat:@" %s", called(P(r[i]))]; say("  barrier for%s", l.UTF8String); ((void (*)(id, SEL, const id *, NSUInteger))o)(s, @selector(memoryBarrierWithResources:count:), r, n); }); });
    for (NSString *n in @[@"updateFence:", @"waitForFence:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, id f) { say("  %s %p", n.UTF8String, f); ((void (*)(id, SEL, id))o)(s, q, f); }); }); }
}
static void commands(id b, NSString *how) {
    if (!b) return; say("%s = command buffer %s", name(P(b), 'C'), how.UTF8String); Class c = object_getClass(b);
    hook(c, @selector(computeCommandEncoder), ^id(IMP o) { return (id)Block_copy(^id(id s) { id e = ((id (*)(id, SEL))o)(s, @selector(computeCommandEncoder)); encoder(e, [NSString stringWithFormat:@"%s compute", called(P(s))]); return e; }); });
    hook(c, @selector(computeCommandEncoderWithDispatchType:), ^id(IMP o) { return (id)Block_copy(^id(id s, NSUInteger t) { id e = ((id (*)(id, SEL, NSUInteger))o)(s, @selector(computeCommandEncoderWithDispatchType:), t); encoder(e, [NSString stringWithFormat:@"%s compute, %s", called(P(s)), t ? "CONCURRENT" : "serial"]); return e; }); });
    hook(c, @selector(computeCommandEncoderWithDescriptor:), ^id(IMP o) { return (id)Block_copy(^id(id s, MTLComputePassDescriptor *d) { id e = ((id (*)(id, SEL, id))o)(s, @selector(computeCommandEncoderWithDescriptor:), d); encoder(e, [NSString stringWithFormat:@"%s compute, %s", called(P(s)), d.dispatchType ? "CONCURRENT" : "serial"]); return e; }); });
    hook(c, @selector(blitCommandEncoder), ^id(IMP o) { return (id)Block_copy(^id(id s) { id e = ((id (*)(id, SEL))o)(s, @selector(blitCommandEncoder)); encoder(e, [NSString stringWithFormat:@"%s blit", called(P(s))]); return e; }); });
    hook(c, @selector(renderCommandEncoderWithDescriptor:), ^id(IMP o) { return (id)Block_copy(^id(id s, MTLRenderPassDescriptor *d) { id e = ((id (*)(id, SEL, id))o)(s, @selector(renderCommandEncoderWithDescriptor:), d); encoder(e, [NSString stringWithFormat:@"%s render to %s, load %lu", called(P(s)), called(P(d.colorAttachments[0].texture)), (unsigned long)d.colorAttachments[0].loadAction]); return e; }); });
    for (NSString *n in @[@"commit", @"enqueue", @"waitUntilCompleted", @"waitUntilScheduled"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s) { NSArray *shots = [n isEqual:@"commit"] && gDir ? [pictures(s) retain] : nil; say("%s %s", called(P(s)), n.UTF8String); ((void (*)(id, SEL))o)(s, q); if (shots) { [s waitUntilCompleted]; keep(called(P(s)), shots); [shots release]; } if ([n isEqual:@"commit"] && gAfter) { if (gAfter > 0) usleep(gAfter * 1000); else [(id<MTLCommandBuffer>)s waitUntilCompleted]; } if ([n hasPrefix:@"wait"]) say("%s %s done, status %lu", called(P(s)), n.UTF8String, (unsigned long)[(id<MTLCommandBuffer>)s status]); }); }); }
    for (NSString *n in @[@"addCompletedHandler:", @"addScheduledHandler:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^(id s, void (^h)(id)) { say("%s %s", called(P(s)), n.UTF8String); ((void (*)(id, SEL, id))o)(s, q, h); }); }); }
}
__attribute__((constructor)) static void begin(void) {
    @autoreleasepool {
        const char *p = getenv("CALLSPY_OUT"); gOut = p ? fopen(p, "w") : NULL; if (!gOut) gOut = stderr; gStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); gDir = getenv("CALLSPY_PICTURES"); gUsed = [NSMutableArray new]; if (getenv("CALLSPY_AFTER_COMMIT")) gAfter = atoi(getenv("CALLSPY_AFTER_COMMIT")); gNames = [[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality valueOptions:NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality] retain];
        id<MTLDevice> d = MTLCreateSystemDefaultDevice(); if (!d) return; Class c = object_getClass(d);
        Class v = object_getClass([[MTLFunctionConstantValues new] autorelease]);       // type 29 int, 33 uint, 41 ushort, 53 bool
        hook(v, @selector(setConstantValue:type:atIndex:), ^id(IMP o) { return (id)Block_copy(^(id s, const void *b, NSUInteger t, NSUInteger i) { say("constant %lu, type %lu =%s", i, t, words(b, t == 53 || t == 45 || t == 49 ? 1 : t == 41 || t == 37 || t == 16 ? 2 : 4)); ((void (*)(id, SEL, const void *, NSUInteger, NSUInteger))o)(s, @selector(setConstantValue:type:atIndex:), b, t, i); }); });
        hook(v, @selector(setConstantValues:type:withRange:), ^id(IMP o) { return (id)Block_copy(^(id s, const void *b, NSUInteger t, NSRange r) { say("constants %lu to %lu, type %lu =%s", r.location, NSMaxRange(r) - 1, t, words(b, 4 * r.length)); ((void (*)(id, SEL, const void *, NSUInteger, NSRange))o)(s, @selector(setConstantValues:type:withRange:), b, t, r); }); });
        hook(v, @selector(setConstantValue:type:withName:), ^id(IMP o) { return (id)Block_copy(^(id s, const void *b, NSUInteger t, NSString *n) { say("constant %s, type %lu =%s", n.UTF8String, t, words(b, 4)); ((void (*)(id, SEL, const void *, NSUInteger, id))o)(s, @selector(setConstantValue:type:withName:), b, t, n); }); });
        hook(c, @selector(newTextureWithDescriptor:), ^id(IMP o) { return (id)Block_copy(^id(id s, id x) { id r = ((id (*)(id, SEL, id))o)(s, @selector(newTextureWithDescriptor:), x); texture(r, @""); return r; }); });
        hook(c, @selector(newTextureWithDescriptor:iosurface:plane:), ^id(IMP o) { return (id)Block_copy(^id(id s, id x, void *f, NSUInteger l) { id r = ((id (*)(id, SEL, id, void *, NSUInteger))o)(s, @selector(newTextureWithDescriptor:iosurface:plane:), x, f, l); texture(r, [NSString stringWithFormat:@"on surface %p", f]); return r; }); });
        hook(c, @selector(newBufferWithLength:options:), ^id(IMP o) { return (id)Block_copy(^id(id s, NSUInteger n, NSUInteger q) { id r = ((id (*)(id, SEL, NSUInteger, NSUInteger))o)(s, @selector(newBufferWithLength:options:), n, q); say("%s = buffer of %lu, options 0x%lx", name(P(r), 'B'), n, q); return r; }); });
        hook(c, @selector(newHeapWithDescriptor:), ^id(IMP o) { return (id)Block_copy(^id(id s, MTLHeapDescriptor *x) { id r = ((id (*)(id, SEL, id))o)(s, @selector(newHeapWithDescriptor:), x); say("%s = heap of %lu, type %ld, tracking %lu", name(P(r), 'H'), x.size, (long)x.type, (unsigned long)x.hazardTrackingMode); if (r) hook(object_getClass(r), @selector(newTextureWithDescriptor:), ^id(IMP p2) { return (id)Block_copy(^id(id h, id y) { id t = ((id (*)(id, SEL, id))p2)(h, @selector(newTextureWithDescriptor:), y); texture(t, [NSString stringWithFormat:@"in heap %s", called(P(h))]); return t; }); }); return r; }); });
        for (NSString *n in @[@"newCommandQueue", @"newCommandQueueWithMaxCommandBufferCount:", @"newCommandQueueWithDescriptor:"]) { SEL q = NSSelectorFromString(n); hook(c, q, ^id(IMP o) { return (id)Block_copy(^id(id s, void *x) { id r = ((id (*)(id, SEL, void *))o)(s, q, x); say("%s = queue", name(P(r), 'Q')); Class k = object_getClass(r);
            for (NSString *m in @[@"commandBuffer", @"commandBufferWithUnretainedReferences", @"commandBufferWithDescriptor:"]) { SEL z = NSSelectorFromString(m); hook(k, z, ^id(IMP w) { return (id)Block_copy(^id(id u, void *y) { id b = ((id (*)(id, SEL, void *))w)(u, z, y); commands(b, [NSString stringWithFormat:@"on %s, %@", called(P(u)), m]); return b; }); }); } return r; }); }); }
    }
}

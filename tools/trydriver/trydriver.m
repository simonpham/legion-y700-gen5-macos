// tools/trydriver: a library that makes ONE program take another copy of the Metal driver than macOS does, so a new driver can be tried on the running tablet
// without an image: DYLD_INSERT_LIBRARIES=trydriver.dylib TRYDRIVER=/path/NMAdrenoMetal.bundle PROGRAM. The desktop and all other programs keep the driver of
// the image. Whoever asks NSBundle for a NMAdrenoMetal.bundle gets that copy; one line on stderr says so.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSString *gCopy;
static IMP gPath, gUrl;

static NSString *mine(NSString *asked) {
    if (![asked.lastPathComponent isEqualToString:@"NMAdrenoMetal.bundle"] || [asked isEqualToString:gCopy]) return asked;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fprintf(stderr, "trydriver: %s instead of %s\n", gCopy.UTF8String, asked.UTF8String); });
    return gCopy;
}
static id withPath(id self, SEL _cmd, NSString *path) { return ((id (*)(id, SEL, NSString *))gPath)(self, _cmd, mine(path)); }
static id withUrl(id self, SEL _cmd, NSURL *url) {
    NSString *path = url.isFileURL ? url.path : nil, *other = path ? mine(path) : nil;
    return ((id (*)(id, SEL, NSURL *))gUrl)(self, _cmd, other == path ? url : [NSURL fileURLWithPath:other isDirectory:YES]);
}

__attribute__((constructor)) static void start(void) {
    const char *copy = getenv("TRYDRIVER");
    if (!copy || !copy[0]) return;
    gCopy = @(copy);
    if (![NSFileManager.defaultManager fileExistsAtPath:gCopy]) { fprintf(stderr, "trydriver: no driver at %s\n", copy); exit(3); }
    gPath = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(initWithPath:)), (IMP)withPath);
    gUrl = method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(initWithURL:)), (IMP)withUrl);
}

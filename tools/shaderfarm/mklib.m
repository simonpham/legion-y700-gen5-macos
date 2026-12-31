// mklib IN.metal OUT.metallib: the system's own Metal compiler (no toolchain needed), and the library's bytes as the driver gets them.
// mklib WORDS.txt FOLDER/: many small shaders, separated by lines "//// NAME" (words.py): one library each, FOLDER/NAME.metallib; says which ones Apple's compiler refuses.
// MKLIB_INVARIANT=1: with MTLCompileOptions.preserveInvariance, which makes [[position, invariant]] a promise.
// MKLIB_MATH=0|1|2: safe, relaxed or fast math (without it: fast, as for programs that ask for nothing).
#import <Metal/Metal.h>
#import <objc/message.h>
static NSData *bytes(id<MTLDevice> d, NSString *source, NSError **e)
{
    MTLCompileOptions *o = [MTLCompileOptions new]; o.libraryType = MTLLibraryTypeExecutable;
    o.preserveInvariance = getenv("MKLIB_INVARIANT") != NULL;
    if (getenv("MKLIB_MATH")) o.mathMode = (MTLMathMode)atoi(getenv("MKLIB_MATH"));
    id<MTLLibrary> l = [d newLibraryWithSource:source options:o error:e];
    const SEL s = NSSelectorFromString(@"libraryDataContents");
    id r = [l respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(l, s) : nil;
    return [r isKindOfClass:NSData.class] && [r length] > 4 && !memcmp([r bytes], "MTLB", 4) ? r : nil;
}
int main(int c, char **v) { @autoreleasepool {
    if (c != 3) return 2;
    id<MTLDevice> d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
    NSString *all = [NSString stringWithContentsOfFile:@(v[1]) encoding:NSUTF8StringEncoding error:nil], *out = @(v[2]);
    if (![out hasSuffix:@"/"]) {
        NSData *b = bytes(d, all, &e);
        if (!b) { fprintf(stderr, "%s\n", e.localizedDescription.UTF8String); return 1; }
        return ![b writeToFile:out atomically:YES];
    }
    NSArray<NSString *> *parts = [all componentsSeparatedByString:@"//// "];
    __block int refused = 0; NSLock *lock = [NSLock new];
    dispatch_apply(parts.count, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^(size_t i) { @autoreleasepool {
        const NSRange line = [parts[i] rangeOfString:@"\n"]; if (!i || line.location == NSNotFound) return;
        NSString *name = [parts[i] substringToIndex:line.location]; NSError *why = nil;
        NSData *b = bytes(d, [parts[i] substringFromIndex:line.location], &why);
        if (b) { [b writeToFile:[out stringByAppendingFormat:@"%@.metallib", name] atomically:YES]; return; }
        NSString *t = why.localizedDescription ?: @"?"; const NSRange r = [t rangeOfString:@"error: "]; if (r.length) t = [t substringFromIndex:r.location];
        [lock lock]; ++refused; printf("Apple refuses %s: %s\n", name.UTF8String, [t componentsSeparatedByString:@"\n"][0].UTF8String); [lock unlock];
    } });
    printf("%lu shaders, %d refused by Apple's own compiler\n", (unsigned long)parts.count - 1, refused);
    return 0; } }

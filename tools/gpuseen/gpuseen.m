// What Activity Monitor would show for the graphics: asks the same Apple framework (SafeEjectGPU) for the load and for every program's graphics time, twice,
// and prints the shares in between. Only reads. (backlog item 89) It asks for one key at a time, by name; ioreg asks for all at once, which is another way into
// the kernel: numbers that are right in ioreg (tools/live/gpureport.sh) say nothing about Activity Monitor.
//   clang -fobjc-arc -framework Foundation -framework Metal -o gpuseen gpuseen.m && ./gpuseen [SECONDS]
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dlfcn.h>
#include <libproc.h>
@interface NSObject (SafeEjectGPUSession)
- (id)initWithDevice:(id<MTLDevice>)device andQueue:(dispatch_queue_t)queue;
- (NSDictionary *)appsByPID;
- (float)getPercentUtilization;
@end
static NSNumber *used(id app) {                                     // a dictionary or an object with that key
    @try { return [app valueForKey:@"accumulatedGPUTime"]; } @catch (NSException *e) { return nil; }
}
int main(int argc, char **argv) { @autoreleasepool {
    const double seconds = argc > 1 ? atof(argv[1]) : 5;
    if (!dlopen("/System/Library/PrivateFrameworks/SafeEjectGPU.framework/SafeEjectGPU", RTLD_NOW)) return puts("no SafeEjectGPU"), 1;
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    const id session = [[NSClassFromString(@"SafeEjectGPUSession") alloc] initWithDevice:gpu andQueue:dispatch_queue_create("gpuseen", NULL)];
    if (!session) return puts("no session"), 1;
    NSDictionary *a = [[session appsByPID] copy];
    (void)[session getPercentUtilization];
    [NSThread sleepForTimeInterval:seconds];
    const float all = [session getPercentUtilization];
    NSDictionary *b = [[session appsByPID] copy];
    printf("%s: %.0f %% busy, %lu programs\n", gpu.name.UTF8String, all, (unsigned long)b.count);
    if (argc > 2) printf("%s\n", [b.allValues.firstObject description].UTF8String);
    NSMutableArray *rows = [NSMutableArray array];
    for (id pid in b) {
        const double ns = used(b[pid]).doubleValue - used(a[pid]).doubleValue;
        char name[64] = "?";
        if (proc_name([pid intValue], name, sizeof name) <= 0) {            // another user's: the framework knows it
            id known = nil;
            @try { known = [b[pid] valueForKey:@"name"]; } @catch (NSException *e) { }
            snprintf(name, sizeof name, "%s", [known isKindOfClass:NSString.class] ? [known UTF8String] : "?");
        }
        [rows addObject:@[@(ns / seconds / 1e7), @(name), @(used(b[pid]).doubleValue / 1e9)]];
    }
    [rows sortUsingComparator:^(NSArray *x, NSArray *y) { return [y[0] compare:x[0]]; }];
    for (NSArray *r in [rows subarrayWithRange:NSMakeRange(0, MIN(6, rows.count))]) printf("%6.1f %%  %9.3f s  %s\n", [r[0] doubleValue], [r[2] doubleValue], [r[1] UTF8String]);
} }

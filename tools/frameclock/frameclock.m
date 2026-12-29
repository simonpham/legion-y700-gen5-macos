// tools/frameclock: how often macOS's frame clock ticks for a program. frameclock [SECONDS]: ticks a second, the interval macOS names, the longest gap.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
@interface Clock : NSObject
@property uint64_t ticks;
@property double last, worst, named;
@end
@implementation Clock
- (void)tick:(CADisplayLink *)link
{
    const double now = CACurrentMediaTime();
    if (self.last && now - self.last > self.worst) self.worst = now - self.last;
    self.last = now, self.named = link.duration, self.ticks += 1;
}
@end
int main(int count, char **words)
{
    @autoreleasepool {
        const double seconds = count > 1 ? atof(words[1]) : 3;
        [NSApplication sharedApplication];
        Clock *clock = [Clock new];
        CADisplayLink *link = [NSScreen.mainScreen displayLinkWithTarget:clock selector:@selector(tick:)];
        [link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        const double from = CACurrentMediaTime();
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
        printf("%.1f ticks a second, macOS says %.2f ms, longest gap %.1f ms\n", clock.ticks / (CACurrentMediaTime() - from), clock.named * 1000, clock.worst * 1000);
        [link invalidate];
    }
    return 0;
}

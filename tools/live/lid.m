// lid SECONDS OWNER [PRESS_AT...]: what macOS makes of the tablet's lid (BACKLOG 58). Prints a line whenever something changes: the time, the lid as the
// power manager knows it and whether it would sleep by it, the displays that take part in the desktop, and where OWNER's front window is. At each PRESS_AT
// (seconds) the power key is pressed for 100 ms, as Y700.app's --tell does it.
// Build: clang -arch arm64 -fobjc-arc -framework Foundation -framework CoreGraphics -framework IOKit -o lid lid.m
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>

static NSString *flag(io_service_t root, CFStringRef key)
{
    id v = CFBridgingRelease(IORegistryEntryCreateCFProperty(root, key, NULL, 0));
    return v ? ([v boolValue] ? @"Yes" : @"No") : @"-";
}

static NSString *look(io_service_t root, NSString *owner)
{
    CGDirectDisplayID ids[8];
    uint32_t n = 0;
    CGGetActiveDisplayList(8, ids, &n);
    NSMutableArray *shown = [NSMutableArray array];
    for (uint32_t i = 0; i < n; ++i) {
        const CGRect r = CGDisplayBounds(ids[i]);
        [shown addObject:[NSString stringWithFormat:@"%@%u%@ %.0fx%.0f at %.0f,%.0f%@", CGDisplayIsBuiltin(ids[i]) ? @"tablet " : @"monitor ", ids[i],
                          CGDisplayIsMain(ids[i]) ? @" main" : @"", r.size.width, r.size.height, r.origin.x, r.origin.y, CGDisplayIsAsleep(ids[i]) ? @" ASLEEP" : @""]];
    }
    [shown sortUsingSelector:@selector(compare:)];
    NSString *where = @"none";
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID))) {
        if (![w[(id)kCGWindowOwnerName] isEqual:owner] || [w[(id)kCGWindowLayer] intValue]) continue;
        CGRect r;
        if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(id)kCGWindowBounds], &r)) where = [NSString stringWithFormat:@"%.0f,%.0f", r.origin.x, r.origin.y];
        break;
    }
    return [NSString stringWithFormat:@"closed %@, would sleep %@ | %@ | window %@", flag(root, CFSTR("AppleClamshellState")), flag(root, CFSTR("AppleClamshellCausesSleep")),
            n ? [shown componentsJoinedByString:@"; "] : @"NO DISPLAY", where];
}

static void press(void)
{
    io_service_t light = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleARMBacklight"));
    const kern_return_t kr = light ? IORegistryEntrySetCFProperties(light, (__bridge CFTypeRef)@{@"BaldurPowerKey": @100}) : KERN_FAILURE;
    if (light) IOObjectRelease(light);
    printf("PRESS (%#x)\n", kr);
}

int main(int count, char **word)
{
    if (count < 3) return 2;
    @autoreleasepool {
        io_service_t root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
        const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent(), end = start + atof(word[1]);
        NSString *before = nil;
        int next = 3;
        while (CFAbsoluteTimeGetCurrent() < end) @autoreleasepool {
            const double at = CFAbsoluteTimeGetCurrent() - start;
            if (next < count && at >= atof(word[next])) {
                printf("%6.1f s  ", at);
                press();
                ++next;
            }
            NSString *now = look(root, @(word[2]));
            if (![now isEqual:before]) printf("%6.1f s  %s\n", at, now.UTF8String);
            before = now;
            fflush(stdout);
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.2, false);
        }
    }
    return 0;
}

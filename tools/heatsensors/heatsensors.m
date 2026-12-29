// heatsensors: the temperature, current and voltage sensors a Mac offers to programs (HID services on Apple's pages 0xff00 and 0xff08), and their values.
// The calls are those that Stats, asitop and others use; Apple does not document them.
//   clang -fobjc-arc -framework Foundation -framework IOKit heatsensors.m -o heatsensors     (tablet: -arch arm64e -mmacosx-version-min=26.0)
#import <Foundation/Foundation.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
typedef struct __IOHIDEvent *IOHIDEventRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
extern int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef, CFDictionaryRef);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef, int64_t, int32_t, int64_t);
extern double IOHIDEventGetFloatValue(IOHIDEventRef, int32_t);

int main(void) {
    @autoreleasepool {
        const struct {const char *what, *unit; int page, usage, event;} kinds[] = {{"temperature", "C", 0xff00, 5, 15}, {"current", "A", 0xff08, 2, 25}, {"voltage", "V", 0xff08, 3, 25}};
        for (unsigned k = 0; k < 3; ++k) {
            IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
            IOHIDEventSystemClientSetMatching(client, (__bridge CFDictionaryRef)@{@"PrimaryUsagePage": @(kinds[k].page), @"PrimaryUsage": @(kinds[k].usage)});
            NSArray *all = CFBridgingRelease(IOHIDEventSystemClientCopyServices(client));
            unsigned silent = 0;
            NSMutableArray *lines = [NSMutableArray array];
            for (id service in all) {
                IOHIDServiceClientRef s = (__bridge IOHIDServiceClientRef)service;
                NSString *name = CFBridgingRelease(IOHIDServiceClientCopyProperty(s, CFSTR("Product")));
                IOHIDEventRef event = IOHIDServiceClientCopyEvent(s, kinds[k].event, 0, 0);
                if (!event) { ++silent; continue; }
                [lines addObject:[NSString stringWithFormat:@"  %@ %.2f %s", name, IOHIDEventGetFloatValue(event, kinds[k].event << 16), kinds[k].unit]];
                CFRelease(event);
            }
            printf("%s: %lu sensors, %u without a value\n", kinds[k].what, (unsigned long)all.count, silent);
            for (NSString *line in [lines sortedArrayUsingSelector:@selector(compare:)]) puts(line.UTF8String);
            CFRelease(client);
        }
    }
    return 0;
}

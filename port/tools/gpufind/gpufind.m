// gpufind: looks for the graphics chip the way Unreal Engine does on Apple silicon. An AppleARMIODevice whose device_type (data) starts with "sgx",
// and below it an IOAccelerator with the registry id that Metal names. Reads only. Exit 0 when it is found.
// xcrun clang -fobjc-arc -arch arm64e -mmacosx-version-min=26.0 -framework Foundation -framework Metal -framework IOKit gpufind.m -o gpufind
// 30 December: found on an M1 Pro (AGXAcceleratorG13X below sgx); on the tablet nothing without baldur-sgx=1.
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <Metal/Metal.h>
int main(void) { @autoreleasepool {
    id<MTLDevice> metal = MTLCreateSystemDefaultDevice(); printf("Metal: %s, registry id 0x%llx\n", metal.name.UTF8String, metal.registryID);
    io_iterator_t all = 0; int seen = 0, sgx = 0, good = 0;
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &all);
    for (io_service_t s; (s = IOIteratorNext(all)); IOObjectRelease(s)) {
        seen++; CFTypeRef t = IORegistryEntryCreateCFProperty(s, CFSTR("device_type"), kCFAllocatorDefault, 0);
        BOOL is = t && CFGetTypeID(t) == CFDataGetTypeID() && CFDataGetLength(t) >= 3 && !strncmp((const char *)CFDataGetBytePtr(t), "sgx", 3); if (t) CFRelease(t);
        if (!is) continue;
        sgx++; io_name_t name = ""; IORegistryEntryGetName(s, name); printf("sgx: %s\n", name);
        io_iterator_t kids = 0; IORegistryEntryGetChildIterator(s, kIOServicePlane, &kids);
        for (io_service_t k; (k = IOIteratorNext(kids)); IOObjectRelease(k)) if (IOObjectConformsTo(k, "IOAccelerator")) {
            uint64_t i = 0; IORegistryEntryGetRegistryEntryID(k, &i); io_name_t c = ""; IOObjectGetClass(k, c); printf("  accelerator: %s, 0x%llx%s\n", c, i, i == metal.registryID ? ", the one Metal names" : ""); good += i == metal.registryID; }
        IOObjectRelease(kids); }
    IOObjectRelease(all); printf("%d AppleARMIODevice, %d of type sgx, %d with Metal's accelerator: %s\n", seen, sgx, good, good == 1 ? "found" : "NOT FOUND"); return good != 1; } }

// mode [HZ [SECONDS]]: the built-in display's modes with the size it has now; with HZ it changes to that rate. macOS goes back as soon as this ends, so it stays for SECONDS.
// Build: clang -fobjc-arc -framework CoreGraphics -framework Foundation -target arm64-apple-macos26 mode.m -o mode
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <unistd.h>
int main(int argc, char **argv)
{
    CGDirectDisplayID ids[8]; uint32_t n = 0, builtin = CGMainDisplayID();
    CGGetOnlineDisplayList(8, ids, &n);
    for (uint32_t i = 0; i < n; ++i) if (CGDisplayIsBuiltin(ids[i])) builtin = ids[i];
    CGDisplayModeRef now = CGDisplayCopyDisplayMode(builtin);
    if (!now) { puts("no mode: the display is off"); return 1; }
    printf("now %zu x %zu, %.1f Hz\n", CGDisplayModeGetPixelWidth(now), CGDisplayModeGetPixelHeight(now), CGDisplayModeGetRefreshRate(now));
    NSArray *all = CFBridgingRelease(CGDisplayCopyAllDisplayModes(builtin, (__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES}));
    for (id m in all) {
        CGDisplayModeRef mode = (__bridge CGDisplayModeRef)m;
        if (CGDisplayModeGetPixelWidth(mode) != CGDisplayModeGetPixelWidth(now) || CGDisplayModeGetWidth(mode) != CGDisplayModeGetWidth(now) ||
            CGDisplayModeGetPixelHeight(mode) != CGDisplayModeGetPixelHeight(now)) continue;
        const double hz = CGDisplayModeGetRefreshRate(mode);
        if (argc < 2) { printf("  %.1f Hz\n", hz); continue; }
        if (hz < atof(argv[1]) - 1 || hz > atof(argv[1]) + 1) continue;
        const CGError e = CGDisplaySetDisplayMode(builtin, mode, NULL);
        printf("%.1f Hz: %d\n", hz, e); fflush(stdout);
        if (!e && argc > 2) sleep((unsigned)atoi(argv[2]));
        return e;
    }
    return argc >= 2;
}

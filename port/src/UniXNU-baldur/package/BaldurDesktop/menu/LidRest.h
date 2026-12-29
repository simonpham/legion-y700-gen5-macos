// SPDX-License-Identifier: BSD-2-Clause-Patent
// The closed lid without a monitor (debug.baldur_lid=2, package/BaldurPlatform/BaldurLid.cpp): macOS puts its display to sleep, as "Lock Screen" in System
// Settings says it also locks. A MacBook would go to sleep as a whole here. This board cannot yet, so macOS only passes the lid on, keeps its display on and
// draws 120 pictures a second behind a dark panel. Whoever listens to the power manager's own message about the lid has to ask for the rest: this does.
//   Opened, or a monitor plugged in: awake again. Woken while closed (a message, a keyboard in the bag): asleep again after ten seconds.
#pragma once
#include <stdbool.h>

enum LidWish { LidNothing, LidSleep, LidWake };
struct LidRest { bool rests; };             // macOS's display has been asked to sleep because of the lid
enum { kLidLooksMs = 10000 };               // so long may something wake the display of a closed tablet

// After every message about the lid or the displays; the same one comes several times.
static inline enum LidWish lid_rest(struct LidRest *r, bool alone, bool closed, bool monitor) {
    const bool rests = alone && closed && !monitor;
    if (rests == r->rests) return LidNothing;
    r->rests = rests;
    return rests ? LidSleep : LidWake;
}

#ifdef __OBJC__
#import <AppKit/AppKit.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOMessage.h>
#import <IOKit/pwr_mgt/IOPM.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#include "KernelSwitch.h"

static struct LidRest gLidRest;
static io_service_t gLidRoot;

static bool lidClosed(void) {
    const id closed = CFBridgingRelease(IORegistryEntryCreateCFProperty(gLidRoot, CFSTR(kAppleClamshellStateKey), NULL, 0));
    return [closed isKindOfClass:NSNumber.class] && [closed boolValue];
}
static bool monitorThere(void) {
    CGDirectDisplayID ids[8];
    uint32_t n = 0;
    if (CGGetOnlineDisplayList(8, ids, &n) != kCGErrorSuccess) return true;     // not known: leave it on
    for (uint32_t i = 0; i < n; ++i) if (!CGDisplayIsBuiltin(ids[i])) return true;
    return false;
}
static void displaySleeps(void) {                                        // for the closed lid, and when nobody is there (IdleRest.h)
    NSError *error = nil;
    if (![NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/pmset"] arguments:@[@"displaysleepnow"] error:&error terminationHandler:nil])
        NSLog(@"Y700: the display should sleep, but pmset: %@", error);
}
static void lidWish(enum LidWish wish) {
    if (wish == LidSleep) displaySleeps();
    else if (wish == LidWake) {
        IOPMAssertionID mine = kIOPMNullAssertionID;
        (void)IOPMAssertionDeclareUserActivity(CFSTR("Y700: the lid is open"), kIOPMUserActiveLocal, &mine);
    }
    if (wish != LidNothing) NSLog(@"Y700: lid %s", wish == LidSleep ? "closed, display to sleep" : "open or a monitor there, display on");
}
static void lidLook(void) { lidWish(lid_rest(&gLidRest, kernel_switch("baldur_lid", 2) == 2, lidClosed(), monitorThere())); }
static void lidMessage(void *mine, io_service_t service, natural_t type, void *argument) {
    (void)mine, (void)service, (void)argument;
    if (type == kIOPMMessageClamshellStateChange) lidLook();
}
static void lidRestStart(void) {
    static IONotificationPortRef port;
    static io_object_t told;
    gLidRoot = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    port = IONotificationPortCreate(kIOMainPortDefault);
    if (!gLidRoot || !port || IOServiceAddInterestNotification(port, gLidRoot, kIOGeneralInterest, lidMessage, NULL, &told)) {
        NSLog(@"Y700: no messages about the lid");
        return;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port), kCFRunLoopCommonModes);
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *changed) { (void)changed; lidLook(); }];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceScreensDidWakeNotification object:nil queue:NSOperationQueue.mainQueue
                                                            usingBlock:^(NSNotification *woke) {
        (void)woke;
        if (gLidRest.rests) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kLidLooksMs * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (gLidRest.rests && !CGDisplayIsAsleep(CGMainDisplayID())) lidWish(LidSleep);
        });
    }];
    lidLook();
}
#endif

// SPDX-License-Identifier: BSD-2-Clause-Patent
// Sensors as macOS knows them: objects of Apple's own class IOHIDEventService, made at run time, as BaldurTouch does for IOHIDDevice. The class is not in any kext we can
// link. Its table is taken from the running one, and three entries are replaced: which class it is, and the two ways to ask it for a value.
// The light (BaldurLight.cpp) and the temperatures (BaldurHeat.cpp) come from here.
#pragma once
#include <IOKit/IOService.h>

namespace baldur_events {

enum Kind : unsigned { kLight, kHeat, kKinds };

struct Answers {
    const char *name;                                       // of our class
    uint32_t type;                                          // kIOHIDEventType...: for somebody who does not say what he wants
    OSObject *(*copy)(const void *sensor, uint32_t type);   // a new event; nullptr: there is no value
};

const char *adopt(Kind kind, const Answers &answers);       // nullptr: fine; else why this macOS is not the one the driver was built for
void enlist(Kind kind);                                     // between OSMetaClass::preModLoad() and postModLoad()
IOService *make(Kind kind);                                 // initialised; its properties come next, then join()
bool join(IOService *sensor, IOService *nub);               // it registers itself for matching
void dispatch(IOService *sensor, OSObject *event);
OSObject *lightEvent(uint32_t lux);                         // no colour is claimed
OSObject *heatEvent(int32_t deci);                          // tenths of a degree Celsius

// What IOHIDEventService asks its provider for: Apple's page, and the usage there.
bool describe(IOService *nub, uint32_t page, uint32_t usage, const char *product);
void setText(IOService *service, const char *key, const char *text);

}  // namespace baldur_events

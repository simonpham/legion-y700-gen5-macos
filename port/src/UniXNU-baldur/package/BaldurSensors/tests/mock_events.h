/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* EventService.cpp as it is, taking over the table of a class that stands for Apple's. For light_host.cpp and heat_host.cpp. */
#pragma once
#include "mock_light.h"
#include <stdlib.h>

struct Event : OSObject {uint32_t type; int64_t value;};
struct IOHIDEventService : IOService {
    std::vector<int64_t> told;
    bool start(IOService *p) override {CHECK(p == provider && getMetaClass()); registered = true; return true;}
    virtual OSObject *copyEvent(uint32_t, OSObject *, IOOptionBits) {return nullptr;}           // 8
    virtual void dispatchEvent(OSObject *event, IOOptionBits) {told.push_back(static_cast<Event *>(event)->value);}
    virtual OSObject *copyMatchingEvent(OSDictionary *) {return nullptr;}                       // 10
    virtual void last() {}
};
struct AppleClass : OSMetaClass {using OSMetaClass::OSMetaClass; OSObject *alloc() const override {return nullptr;}};
bool gWrong;
const OSMetaClass *appleClass()
{
    alignas(0x4000) static uint8_t at[sizeof(AppleClass)];
    static const OSMetaClass *made = new (at) AppleClass("IOHIDEventService", nullptr, unsigned(sizeof(IOHIDEventService)) + gWrong);
    return made;
}
const OSMetaClass *OSMetaClass::getMetaClassWithName(const OSSymbol *s) {return s->s == "IOHIDEventService" ? appleClass() : nullptr;}
IOHIDEventService gPattern;
IOHIDEventService *gMade;                                           // the last one
std::vector<IOHIDEventService *> gAllMade;
void construct(void *at, const OSMetaClass *meta) {CHECK(meta && !strncmp(meta->name, "Baldur", 6)); gAllMade.push_back(gMade = new (at) IOHIDEventService);}
OSObject *event(uint32_t type, int64_t value)
{
    Event *e = new Event;
    e->type = type;
    e->value = value;
    return e;
}
OSObject *light(uint64_t time, uint32_t lux, uint32_t a, uint32_t b, uint32_t c, uint32_t d, uint32_t options)
{
    CHECK(time && !a && !b && !c && !d && !options);
    return event(12, lux);
}
OSObject *heat(uint64_t time, int32_t degrees, uint32_t options) {CHECK(time && !options); return event(15, degrees);}
#define BALDUR_EVENT_METACLASS_VA reinterpret_cast<uintptr_t>(appleClass())
#define BALDUR_EVENT_C2_VA reinterpret_cast<uint64_t>(&construct)
#define BALDUR_EVENT_LIGHT_VA reinterpret_cast<uint64_t>(&light)
#define BALDUR_EVENT_HEAT_VA reinterpret_cast<uint64_t>(&heat)
#define BALDUR_EVENT_VTABLE_VA (*reinterpret_cast<uint64_t *>(&gPattern))
#define BALDUR_EVENT_INSTANCE_SIZE sizeof(IOHIDEventService)
#define BALDUR_EVENT_SLOT_COUNT 12u
#define BALDUR_EVENT_SLOT_GET_METACLASS 2u
#define BALDUR_EVENT_SLOT_COPY_EVENT 8u
#define BALDUR_EVENT_SLOT_DISPATCH 9u
#define BALDUR_EVENT_SLOT_COPY_MATCHING 10u
static const uint16_t kBaldurEventDiversity[12] = {};
#include "../EventService.cpp"

OSBoolean gTrue;
OSBoolean *const kOSBooleanTrue = &gTrue;
kmod_info_t g_kernel_kmod_info = {"k"};

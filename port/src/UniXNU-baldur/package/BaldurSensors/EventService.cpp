// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "EventService.h"
#include <kern/clock.h>
#include <libkern/OSKextLib.h>
#include <libkern/c++/OSArray.h>
#include <libkern/c++/OSBoolean.h>
#include <libkern/c++/OSDictionary.h>
#include <libkern/c++/OSNumber.h>
#include <libkern/c++/OSString.h>
#include <libkern/c++/OSSymbol.h>
#include <ptrauth.h>
#include "BaldurEventSlots.h"                                       // scripts/baldur_event_abi.py: Apple's class in the pinned kernel collection

namespace baldur_events {
namespace {

constexpr uint16_t kObjectDiversity = 0xcda1;                       // of an OSObject's table pointer

struct Sensor {uint8_t bytes[BALDUR_EVENT_INSTANCE_SIZE];};

class SensorClass final : public OSMetaClass {
public:
    static void *operator new(size_t, void *p) noexcept {return p;}
    SensorClass(const char *name, const OSMetaClass *super) : OSMetaClass(name, super, sizeof(Sensor)) {}
    OSObject *alloc() const override {return nullptr;}
};

// The running class, once it has been compared with the one the driver was built with. The kinds find the same, so it does not matter who comes first.
const OSMetaClass *gAppleClass;
const uint64_t *gApple;                                             // its table
uintptr_t gSlide;

struct Made {
    Answers answers;
    uint64_t table[BALDUR_EVENT_SLOT_COUNT];
    const OSMetaClass *meta;
    alignas(SensorClass) uint8_t metaAt[sizeof(SensorClass)];
} gMadeKinds[kKinds];

template <typename F> F function(uint64_t va)
{
    return reinterpret_cast<F>(ptrauth_sign_unauthenticated(reinterpret_cast<void *>(va + gSlide), ptrauth_key_function_pointer, 0));
}
template <typename F> F appleSlot(unsigned slot)
{
    return reinterpret_cast<F>(ptrauth_auth_and_resign(reinterpret_cast<void *>(gApple[slot]), ptrauth_key_function_pointer,
                                                       ptrauth_blend_discriminator(&gApple[slot], kBaldurEventDiversity[slot]),
                                                       ptrauth_key_function_pointer, 0));
}
void replace(uint64_t *table, unsigned slot, void *with)
{
    table[slot] = reinterpret_cast<uint64_t>(ptrauth_sign_unauthenticated(ptrauth_strip(with, ptrauth_key_function_pointer), ptrauth_key_function_pointer,
                                                                          ptrauth_blend_discriminator(&table[slot], kBaldurEventDiversity[slot])));
}

// The three entries of ours, for each kind. They are called through a table, so each kind needs functions of its own.
template <unsigned K> const OSMetaClass *metaClass(const void *) {return gMadeKinds[K].meta;}
template <unsigned K> OSObject *copyEvent(void *self, uint32_t type, OSObject *, IOOptionBits) {return gMadeKinds[K].answers.copy(self, type);}
template <unsigned K> OSObject *copyMatchingEvent(void *self, OSDictionary *wanted)
{
    const OSNumber *type = wanted ? OSDynamicCast(OSNumber, wanted->getObject("EventType")) : nullptr;
    return gMadeKinds[K].answers.copy(self, type ? type->unsigned32BitValue() : gMadeKinds[K].answers.type);
}
struct Ours {void *meta, *copy, *matching;};
template <unsigned K> Ours ours()
{
    return {reinterpret_cast<void *>(&metaClass<K>), reinterpret_cast<void *>(&copyEvent<K>), reinterpret_cast<void *>(&copyMatchingEvent<K>)};
}

const OSMetaClass *findClass(const char *name)
{
    const OSSymbol *symbol = OSSymbol::withCString(name);
    const OSMetaClass *found = symbol ? OSMetaClass::getMetaClassWithName(symbol) : nullptr;
    OSSafeReleaseNULL(symbol);
    return found;
}

}  // namespace

// Nothing is called before everything about it has been compared with the table this driver was built with.
const char *adopt(Kind kind, const Answers &answers)
{
    const OSMetaClass *meta = findClass("IOHIDEventService");
    if (!meta && !OSKextLoadKextWithIdentifier("com.apple.iokit.IOHIDFamily")) meta = findClass("IOHIDEventService");
    if (!meta) return "IOHIDEventService is not there";
    if (meta->getClassSize() != BALDUR_EVENT_INSTANCE_SIZE) return "IOHIDEventService has another size";
    const uintptr_t slide = reinterpret_cast<uintptr_t>(meta) - BALDUR_EVENT_METACLASS_VA;
    if (slide & 0x3fff) return "IOHIDEventService is somewhere else";
    const uint64_t *apple = reinterpret_cast<const uint64_t *>(BALDUR_EVENT_VTABLE_VA + slide);
    for (unsigned i = 0; i < BALDUR_EVENT_SLOT_COUNT; ++i) {
        const uintptr_t at = reinterpret_cast<uintptr_t>(ptrauth_strip(reinterpret_cast<void *>(apple[i]), ptrauth_key_function_pointer));
        if (at >> 48 != BALDUR_EVENT_VTABLE_VA >> 48 || at & 3) return "IOHIDEventService's table is not where it should be";
    }
    Made &made = gMadeKinds[kind];
    for (unsigned i = 0; i < BALDUR_EVENT_SLOT_COUNT; ++i) {
        made.table[i] = reinterpret_cast<uint64_t>(ptrauth_auth_and_resign(
            reinterpret_cast<void *>(apple[i]), ptrauth_key_function_pointer, ptrauth_blend_discriminator(&apple[i], kBaldurEventDiversity[i]),
            ptrauth_key_function_pointer, ptrauth_blend_discriminator(&made.table[i], kBaldurEventDiversity[i])));
    }
    const Ours own = kind == kLight ? ours<kLight>() : ours<kHeat>();
    replace(made.table, BALDUR_EVENT_SLOT_GET_METACLASS, own.meta);
    replace(made.table, BALDUR_EVENT_SLOT_COPY_EVENT, own.copy);
    replace(made.table, BALDUR_EVENT_SLOT_COPY_MATCHING, own.matching);
    made.answers = answers;
    gSlide = slide;
    gApple = apple;
    gAppleClass = meta;
    return nullptr;
}

void enlist(Kind kind) {gMadeKinds[kind].meta = new (gMadeKinds[kind].metaAt) SensorClass(gMadeKinds[kind].answers.name, gAppleClass);}

IOService *make(Kind kind)
{
    Made &made = gMadeKinds[kind];
    void *at = OSObject::operator new(sizeof(Sensor));
    if (!at) return nullptr;
    memset(at, 0, sizeof(Sensor));
    function<void (*)(void *, const OSMetaClass *)>(BALDUR_EVENT_C2_VA)(at, made.meta);
    void *table = ptrauth_sign_unauthenticated(static_cast<void *>(made.table), ptrauth_key_cxx_vtable_pointer, ptrauth_blend_discriminator(at, kObjectDiversity));
    memcpy(at, &table, sizeof table);
    IOService *sensor = static_cast<IOService *>(at);
    if (!sensor->init()) return nullptr;                            // left alone, as every half-made one: nobody else has it
    sensor->setProperty("Built-In", kOSBooleanTrue);
    sensor->setProperty("HIDServiceSupport", kOSBooleanTrue);
    return sensor;
}

bool join(IOService *sensor, IOService *nub)
{
    if (!sensor->attach(nub)) return false;
    if (sensor->start(nub)) return true;
    sensor->detach(nub);
    return false;
}

void dispatch(IOService *sensor, OSObject *event)
{
    appleSlot<void (*)(void *, OSObject *, IOOptionBits)>(BALDUR_EVENT_SLOT_DISPATCH)(sensor, event, 0);
}

OSObject *lightEvent(uint32_t lux)                                  // IOHIDEvent::ambientLightSensorEvent(time, level, four channels, options)
{
    using Make = OSObject *(*)(uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);
    return function<Make>(BALDUR_EVENT_LIGHT_VA)(mach_absolute_time(), lux, 0, 0, 0, 0, 0);
}
OSObject *heatEvent(int32_t deci)                                   // IOHIDEvent::temperatureEvent(time, degrees as 16.16, options)
{
    using Make = OSObject *(*)(uint64_t, int32_t, uint32_t);
    return function<Make>(BALDUR_EVENT_HEAT_VA)(mach_absolute_time(), deci * 65536 / 10, 0);
}

void setText(IOService *service, const char *key, const char *text)
{
    if (OSString *s = OSString::withCString(text)) {
        service->setProperty(key, s);
        s->release();
    }
}

bool describe(IOService *nub, uint32_t page, uint32_t usage, const char *product)
{
    const struct {const char *key; uint32_t value;} both[] = {{"DeviceUsagePage", page}, {"DeviceUsage", usage}};
    OSDictionary *pair = OSDictionary::withCapacity(2);
    OSArray *pairs = OSArray::withCapacity(1);
    bool good = pair && pairs;
    for (unsigned i = 0; good && i < 2; ++i) {
        OSNumber *n = OSNumber::withNumber(both[i].value, 32);
        good = n && pair->setObject(both[i].key, n);
        OSSafeReleaseNULL(n);
    }
    good = good && pairs->setObject(pair) && nub->setProperty("DeviceUsagePairs", pairs);
    OSSafeReleaseNULL(pair);
    OSSafeReleaseNULL(pairs);
    nub->setProperty("Built-In", kOSBooleanTrue);
    setText(nub, "Product", product);
    return good;
}

}  // namespace baldur_events

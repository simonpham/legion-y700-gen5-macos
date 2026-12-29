// SPDX-License-Identifier: BSD-2-Clause-Patent
// Temperatures for the programs that show them, offered as on a Mac: one HID service each on Apple's page 0xff00, usage 5, under the names such programs know. Without
// any, 3DMark is said to crash (MiaM1ku, 8a14d7c). A value is read when somebody asks and at no other time.
//   baldur-heat-sensors=1   offers them (0, the default: none, as before)
#include <IOKit/IOLib.h>
#include <IOKit/IOPlatformExpert.h>
#include <IOKit/IOService.h>
#include <kern/thread.h>
#include <mach/kmod.h>
#include <pexpert/pexpert.h>
#include "BaldurHeat.h"
#include "EventService.h"

#define BH_LOG(format, ...) IOLog("BALDUR Heat: " format "\n", ##__VA_ARGS__)

extern kmod_info_t g_kernel_kmod_info;
// Tenths of a degree, -1000: not known. Their owners read the chip: BaldurCpuFreq.cpp, IcelandGpuPower.cpp and BaldurDrivers.cpp.
extern "C" int32_t baldur_cpu_temp_deci(uint32_t cluster) __attribute__((weak_import));
extern "C" int32_t iceland_gpu_temp_deci(void) __attribute__((weak_import));
extern "C" int32_t iceland_battery_temp_deci(void) __attribute__((weak_import));

namespace {

constexpr uint32_t kEventType = 15;                                 // kIOHIDEventTypeTemperature
constexpr uint32_t kUsagePage = 0xff00, kUsage = 5;                 // Apple's, of its temperature sensors
constexpr int32_t kUnknown = -1000;

struct Place {const char *name; int32_t (*deci)();};
constexpr Place kPlaces[] = {
    {"eACC MTR Temp Sensor0", [] {return baldur_cpu_temp_deci ? baldur_cpu_temp_deci(0) : kUnknown;}},      // the hottest of the six small cores
    {"pACC MTR Temp Sensor0", [] {return baldur_cpu_temp_deci ? baldur_cpu_temp_deci(1) : kUnknown;}},      // of the two big ones
    {"GPU MTR Temp Sensor0", [] {return iceland_gpu_temp_deci ? iceland_gpu_temp_deci() : kUnknown;}},
    {"gas gauge battery", [] {return iceland_battery_temp_deci ? iceland_battery_temp_deci() : kUnknown;}},
};
constexpr unsigned kCount = sizeof kPlaces / sizeof *kPlaces;
const void *gSensors[kCount];

OSObject *copyHeat(const void *sensor, uint32_t type)
{
    if (type != kEventType) return nullptr;
    for (unsigned i = 0; i < kCount; ++i) {
        if (__atomic_load_n(&gSensors[i], __ATOMIC_ACQUIRE) != sensor) continue;
        const int32_t deci = kPlaces[i].deci();
        return deci > -400 && deci < 1500 ? baldur_events::heatEvent(deci) : nullptr;       // what no part of this tablet has is no value
    }
    return nullptr;
}
constexpr baldur_events::Answers kAnswers = {"BaldurHeatSensor", kEventType, copyHeat};

void publish(void *, wait_result_t)
{
    if (const char *wrong = baldur_events::adopt(baldur_events::kHeat, kAnswers)) {
        BH_LOG("off: %s; this macOS is not the one the driver was built for", wrong);
    } else if (void *handle = OSMetaClass::preModLoad(g_kernel_kmod_info.name); !handle) {
        BH_LOG("off: no class can be registered");
    } else {
        baldur_events::enlist(baldur_events::kHeat);
        const bool taken = OSMetaClass::postModLoad(handle) == kOSReturnSuccess;
        IOService *platform = IOService::getPlatform();
        unsigned offered = 0;
        for (unsigned i = 0; taken && platform && i < kCount; ++i) {
            IOService *nub = OSTypeAlloc(IOService), *sensor = nullptr;
            if (!nub || !nub->init() || !baldur_events::describe(nub, kUsagePage, kUsage, kPlaces[i].name)) continue;
            nub->setProperty("LocationID", 0x54000000u + i, 32);
            if (!nub->attach(platform)) continue;
            if (nub->start(platform) && (sensor = baldur_events::make(baldur_events::kHeat))) {
                __atomic_store_n(&gSensors[i], sensor, __ATOMIC_RELEASE);                   // it may be asked before join() is back
                if (baldur_events::join(sensor, nub)) {
                    ++offered;
                    continue;
                }
                __atomic_store_n(&gSensors[i], nullptr, __ATOMIC_RELEASE);
            }
            nub->detach(platform);
        }
        BH_LOG("%u of %u temperatures are offered to programs", offered, kCount);
    }
    (void)thread_terminate(current_thread());
}

}  // namespace

extern "C" void baldur_heat_start(void)
{
    uint32_t on = 0;
    thread_t thread = nullptr;
    if (PE_parse_boot_argn("baldur-heat-sensors", &on, sizeof on) && on && kernel_thread_start(publish, nullptr, &thread) == KERN_SUCCESS) thread_deallocate(thread);
}

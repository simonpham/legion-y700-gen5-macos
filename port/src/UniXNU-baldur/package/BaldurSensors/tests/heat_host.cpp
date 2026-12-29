// SPDX-License-Identifier: BSD-2-Clause-Patent
// BaldurHeat.cpp as it is: heat_host 0 | 1 | 1 wrong. What a program gets that asks each sensor, and that nobody reads the chip before.
#include "mock_light.h"
#include <stdlib.h>
#define CHECK(x) ((x) ? (void)0 : (printf("%s:%d: %s\n", __FILE__, __LINE__, #x), exit(1)))
#include "mock_events.h"

typedef int wait_result_t, kern_return_t;
typedef void *thread_t;
enum {KERN_SUCCESS = 0};
thread_t current_thread() {return nullptr;}
int thread_terminate(thread_t) {return 0;}
void thread_deallocate(thread_t) {}
kern_return_t kernel_thread_start(void (*f)(void *, wait_result_t), void *a, thread_t *) {f(a, 0); return 0;}
#include "../BaldurHeat.cpp"

uint32_t gOn;
bool PE_parse_boot_argn(const char *name, void *value, int bytes) {CHECK(bytes == 4 && !strcmp(name, "baldur-heat-sensors")); memcpy(value, &gOn, 4); return true;}
std::string gLog;
void IOLog(const char *format, ...)
{
    char line[300];
    va_list list;
    va_start(list, format);
    vsnprintf(line, sizeof line, format, list);
    va_end(list);
    gLog += line;
}
OSIterator *IOService::getMatchingServices(OSDictionary *) {return nullptr;}
int32_t gDeci[4] = {481, 523, 397, 352};
unsigned gReads;
extern "C" int32_t baldur_cpu_temp_deci(uint32_t cluster) {CHECK(cluster < 2); ++gReads; return gDeci[cluster];}
extern "C" int32_t iceland_gpu_temp_deci(void) {++gReads; return gDeci[2];}
extern "C" int32_t iceland_battery_temp_deci(void) {++gReads; return gDeci[3];}

int main(int argc, char **argv)
{
    CHECK(argc >= 2);
    gOn = uint32_t(atoi(argv[1]));
    gWrong = argc > 2;
    baldur_heat_start();
    CHECK(!gReads);                                                 // not before somebody asks
    if (!gOn || gWrong) {
        CHECK(gAllMade.empty() && (!gOn || gLog.find("off: IOHIDEventService has another size") != std::string::npos));
        return 0;
    }
    CHECK(gAllMade.size() == 4 && gLog.find("4 of 4") != std::string::npos);
    const char *const names[4] = {"eACC MTR Temp Sensor0", "pACC MTR Temp Sensor0", "GPU MTR Temp Sensor0", "gas gauge battery"};
    for (unsigned i = 0; i < 4; ++i) {
        IOHIDEventService *volatile sensor = gAllMade[i];           // the table, not what the compiler knows
        IOService *nub = sensor->provider;
        CHECK(sensor->registered && !strcmp(sensor->getMetaClass()->name, "BaldurHeatSensor") && !nub->registered);
        CHECK(static_cast<OSString *>(nub->getProperty("Product"))->s == names[i]);
        const OSArray *pairs = static_cast<OSArray *>(nub->getProperty("DeviceUsagePairs"));
        const OSDictionary *pair = static_cast<OSDictionary *>(pairs->all.at(0));
        CHECK(static_cast<OSNumber *>(pair->getObject("DeviceUsagePage"))->v == 0xff00 && static_cast<OSNumber *>(pair->getObject("DeviceUsage"))->v == 5);
        const auto asked = [&] {return static_cast<Event *>(sensor->copyEvent(15, nullptr, 0));};
        const unsigned before = gReads;
        CHECK(asked()->type == 15 && asked()->value == gDeci[i] * 65536 / 10 && gReads == before + 2);
        CHECK(static_cast<Event *>(sensor->copyMatchingEvent(nullptr))->value == gDeci[i] * 65536 / 10);
        CHECK(!sensor->copyEvent(12, nullptr, 0) && gReads == before + 3);     // somebody wants light: the chip is not read
        const int32_t kept = gDeci[i];
        gDeci[i] = -1000;                                           // not known (yet)
        CHECK(!asked());
        gDeci[i] = -52;                                             // a battery in winter
        CHECK(asked()->value == -52 * 65536 / 10);
        gDeci[i] = kept;
    }
    puts("temperatures: right");
    return 0;
}

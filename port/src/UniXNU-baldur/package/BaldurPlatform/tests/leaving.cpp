// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of what must still be said before a restart (BaldurPowerOff.cpp, Nap.h): the battery's link rests for a second at a time while the tablet is
// dark, and between "writing the file systems" and the reset there are 145 to 380 ms (m3-log*). Its rest ends at once, whenever the news comes.
// And that the connectors are given back (baldur-leave-ports): while the devices still work, both drivers at once, waited for, once, and not for ever.
#include <cstdio>
#include <cstdlib>
#include "../BaldurPowerOff.cpp"
#include "../../Nap.h"
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)

extern "C" {
int (*PE_halt_restart)(unsigned int);
unsigned panic_active(void) {return 0;}
int get_system_inshutdown(void) {return 0;}
int get_system_inuserspacereboot(void) {return 0;}
int IOPMRootDomainGetWillShutdown(void) {return 0;}
int reboot_kernel(int, char *) {return 0;}
int native_ufs_store_sync(void) {return 1;}
void boot_log_flush_now(void) {}
void boot_reset_watchdog_stop(void) {}
bool baldur_sd_shutdown(void) {return true;}
bool baldur_dp_leave(void);
bool baldur_usb_leave(void);
}
struct Driver {
    uint64_t needs = 0, askedAt = 0;                            // ms from the first question until it is done
    unsigned asked = 0;
    bool leave() {if (!asked++) askedAt = baldur_platform_ms(); return baldur_platform_ms() - askedAt >= needs;}
};
static Driver monitor, usb;
bool baldur_dp_leave(void) {return monitor.leave();}
bool baldur_usb_leave(void) {return usb.leave();}
static bool gSpeaks;
bool baldur_battery_talks(void) {return __atomic_load_n(&gSpeaks, __ATOMIC_ACQUIRE);}
static volatile uint32_t gNews;
void baldur_battery_news(void) {baldur_news(&gNews);}
void baldur_bell_off(void) {}
static void rest(uint32_t ms) {baldur_nap(&gNews, __atomic_load_n(&gNews, __ATOMIC_SEQ_CST), ms);}  // as the battery's thread does it

static uint64_t took(void (*body)())
{
    const uint64_t from = baldur_platform_ms();
    body();
    return baldur_platform_ms() - from;
}
static void later(void *(*body)(void *)) {pthread_t t; CHECK(!pthread_create(&t, nullptr, body, nullptr)); pthread_detach(t);}

int main()
{
    gLevel = 1;
    CHECK(took([] {rest(300);}) >= 295);                                                            // nothing happens: the whole rest
    enter(Processes);
    CHECK(took([] {rest(300);}) >= 295);                                                            // programs still end: no hurry

    later([](void *) -> void * {usleep(100000); baldur_platform_shutdown_begin(0); return nullptr;});
    const uint64_t during = took([] {rest(5000);});
    CHECK(during >= 90 && during < 1500 && baldur_platform_leaving());
    static const uint32_t noted = gNews - 1;                                                        // it began between noting the counter and the rest
    CHECK(took([] {baldur_nap(&gNews, noted, 5000);}) < 1500);

    set(gStage, uint32_t(Processes));
    testBeforeWait = [] {baldur_platform_shutdown_begin(0);};                                       // it begins between the last look and the rest
    CHECK(took([] {rest(5000);}) < 1500);

    // The last step waits for the goodbye, and not for ever.
    CHECK(took(waitForGoodbye) < 100);
    gSpeaks = true;
    later([](void *) -> void * {usleep(100000); __atomic_store_n(&gSpeaks, false, __ATOMIC_RELEASE); return nullptr;});
    const uint64_t goodbye = took(waitForGoodbye);
    CHECK(goodbye >= 90 && goodbye < 1400);
    gSpeaks = true;
    CHECK(took(waitForGoodbye) >= 1490);

    // The connectors: nothing with the switch off, which is how it starts.
    baldur_platform_poweroff(2);
    CHECK(testSwitch && !strcmp(testSwitch->oid_name, "baldur_leave_ports"));
    const auto turn = [](uint32_t to) {sysctl_req r = {true, to}; return testSwitch->oid_handler(testSwitch, nullptr, 0, &r);};
    gSpeaks = false;
    const auto restarts = [](uint64_t monitorNeeds, uint64_t usbNeeds) {                            // XNU's message, which it waits for
        monitor = {monitorNeeds}, usb = {usbNeeds};
        set(gStage, uint32_t(FileSystems));
        set(gPortsAsked, 0u);
        return took([] {powerMessage(nullptr, nullptr, kIOMessageSystemWillRestart, nullptr, nullptr, 0);});
    };
    CHECK(restarts(300, 300) < 50 && !monitor.asked && !usb.asked && get(gStage) == Devices);
    CHECK(turn(2) == EINVAL && turn(1) == 0);
    const uint64_t both = restarts(200, 300);
    CHECK(both >= 295 && both < 450 && monitor.asked && usb.askedAt - monitor.askedAt < 50);        // not one after the other
    const unsigned questions = usb.asked;
    CHECK(took(givePortsBack) < 50 && usb.asked == questions);                                      // the last step asks only if nobody has yet
    CHECK(restarts(0, 0) < 50 && monitor.asked == 1 && usb.asked == 1);                             // nothing was taken
    const uint64_t stuck = restarts(0, 1000000);
    CHECK(stuck >= kPortsMs - 5 && stuck < kPortsMs + 500 && stuck < kDevicesMs);                   // before the guard loses its patience
    set(gPortsAsked, 0u), powerMessage(nullptr, nullptr, kIOMessageSystemPagingOff, nullptr, nullptr, 0);
    CHECK(!get(gPortsAsked));                                                                       // the file systems are still being written
    std::puts("leaving: all passed");
}

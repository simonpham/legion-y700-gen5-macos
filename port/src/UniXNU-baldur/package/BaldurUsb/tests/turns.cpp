// SPDX-License-Identifier: BSD-2-Clause-Patent
// The driver's own thread (BaldurUsb.cpp, work()) through a day: a host, its rest in the dark, a computer at the port, a controller that breaks, a sleep. At every
// moment of it macOS may go to sleep or the tablet may restart. Then the port is given back within seconds, whoever waits hears of it only after that, and nothing
// is started until macOS is awake, or ever again. Each such moment is a process of its own, split off there.
// Not shown here: the driver's thread between two lines of sleepMessage(), which is why that one notes the sleep before the debt.
#include <cstdarg>
#include <map>
#include <string>
#include <sys/wait.h>
#include <unistd.h>
#include "turns_kernel.h"
#define strlcpy(to, from, size) snprintf(to, size, "%s", from)
#define printf(...) told(__VA_ARGS__)
#define __atomic_load_n(at, order) (moment(), __atomic_load_n(at, order))
#define __atomic_exchange_n(at, value, order) (moment(), __atomic_exchange_n(at, value, order))
#include "BaldurUsb.cpp"
#undef printf
#undef __atomic_load_n
#undef __atomic_exchange_n
#include <sys/mman.h>
#include <vector>

unsigned long gPhysBase = 0x80000000, gPhysSize = 0x40000000;
uint64_t arm_vm_outside_base, arm_vm_outside_end;
World world;

namespace {

std::map<uint64_t, uint32_t> registers = {{kTestCore, 0x20}, {kTestCore + 4, 2u << 24}, {kTestCore + 0x18, 0x1000}, {kSwitchPinPa, 0x205}, {kSwitchPinPa + 4, 0}};
std::string lastLines;

enum Act {None, Restart, Sleep};
Act acted;
bool inside, over;                                  // in the test's own calls; the port was given back (Restart), or macOS sleeps (Sleep)
uint64_t actedAt, overAt, moments;
unsigned startsThen;
bool owed, awake;
IOPowerStateChangeNotification note = {&note, 0};

[[noreturn]] void fail(const char *what)
{
    fprintf(stderr, "%smoment %llu, %llu ms, %s: FAILED: %s\n", lastLines.c_str(), moments, world.ms, acted == Restart ? "a restart" : acted == Sleep ? "a sleep" : "the day", what);
    fflush(stderr);
    _exit(1);
}
#define CHECK(x) ((x) ? void() : fail(#x))

bool stopped() {return !world.powered && !world.stream && !world.host && !world.device && registers[kSwitchPinPa] == 0x205 && !registers[kSwitchPinPa + 4];}

// The day, by the clock (ms).
struct Event {uint64_t at; void (*what)();};
bool sleepsToday = true;
const Event kDay[] = {
    {70000, [] {world.lit = false;}},               // a minute later the host goes
    {160000, [] {world.lit = true;}},
    {170000, [] {world.fed = 1;}},                  // a computer
    {200000, [] {world.fed = 0;}},
    {210000, [] {world.broken = true;}},
    {250000, [] {if (sleepsToday) (void)sleepMessage(nullptr, nullptr, kIOMessageSystemWillSleep, nullptr, &note, sizeof note);}},
    {256000, [] {if (sleepsToday) (void)sleepMessage(nullptr, nullptr, kIOMessageSystemHasPoweredOn, nullptr, nullptr, 0);}},
    {270000, nullptr},
};
unsigned nextEvent;
bool dayOver() {return !kDay[nextEvent].what && world.ms >= kDay[nextEvent].at;}

void act(Act what)
{
    acted = what, actedAt = world.ms;
    if (what == Restart) return;
    sleepsToday = false;
    (void)sleepMessage(nullptr, nullptr, kIOMessageSystemWillSleep, nullptr, &note, sizeof note);
    owed = note.returnValue != 0;
}
void goOn()                                         // after act(), at every moment
{
    const uint64_t since = world.ms - actedAt;
    if (acted == Restart) {
        if (!over) {
            if (!baldur_usb_leave()) return CHECK(since < 2000);
            over = true, overAt = world.ms, startsThen = world.starts;
        }
        CHECK(stopped() && world.supplies && world.starts == startsThen);
        if (world.ms - overAt > 40000) _exit(0);
        return;
    }
    if (!over) {
        if (owed) return CHECK(since < 2000);       // acknowledgeSleepWakeNotification() below sets over
        if (since < 2000) return;                   // nobody was there to answer: soon it is stopped all the same
        over = true, overAt = world.ms, startsThen = world.starts;
    }
    if (!awake) {
        CHECK(stopped() && world.starts == startsThen);
        if (world.ms - overAt < 8000) return;
        world.lit = true;
        (void)sleepMessage(nullptr, nullptr, kIOMessageSystemHasPoweredOn, nullptr, nullptr, 0);
        awake = true, overAt = world.ms;
        return;
    }
    if (world.host || world.device) _exit(0);
    CHECK(world.ms - overAt < 2000);
}

// Which moments are worth a process each: those near a change of anything, and now and then one in between. The first run through the day finds them.
struct Plan {uint32_t count, at[4096];} *plan;
bool finding;
unsigned nextMoment, tried;
int shapeBefore = -1;
void split()
{
    for (const Act what : {Restart, Sleep}) {
        if (what == Sleep && gRest) continue;       // it does so already
        fflush(stdout);
        const pid_t child = fork();
        if (!child) {
            act(what);
            return;
        }
        int status = 0;
        if (child < 0 || waitpid(child, &status, 0) != child || status) _exit(1);
        ++tried;
    }
}

}  // namespace

void moment()
{
    if (inside) return;
    inside = true;
    ++moments;
    if (acted) {
        goOn();
    } else if (finding) {
        const int shape = world.powered | world.stream << 1 | world.host << 2 | world.device << 3 | world.supplies << 4 | world.broken << 5 | (gRest != 0) << 6 | gTending << 7;
        if (shape != shapeBefore || moments % 1009 == 0) CHECK(plan->count < 4096), plan->at[plan->count++] = uint32_t(moments);
        shapeBefore = shape;
        if (dayOver()) _exit(0);
    } else {
        constexpr unsigned kAround = 40;
        while (nextMoment < plan->count && plan->at[nextMoment] + kAround < moments) ++nextMoment;
        if (nextMoment < plan->count && moments + kAround >= plan->at[nextMoment]) split();
        if (!acted && dayOver()) {
            CHECK(gRests == 1 && gBroken.tries() == 1 && world.seen && world.starts >= 6 && world.host);
            printf("turns: a restart and a sleep at %u moments of %llu: the port was given back each time\n", tried, moments);
            fflush(stdout);
            _exit(0);
        }
    }
    inside = false;
}
void advance(uint32_t ms)
{
    moment();
    for (const uint64_t end = world.ms + ms; world.ms < end;) {
        ++world.ms;
        if (kDay[nextEvent].what && world.ms >= kDay[nextEvent].at) {
            const bool was = inside;
            inside = true;
            kDay[nextEvent++].what();
            inside = was;
        }
    }
    moment();
}
void told(const char *format, ...)
{
    char line[300];
    va_list a;
    va_start(a, format);
    vsnprintf(line, sizeof line, format, a);
    va_end(a);
    lastLines += line;
    if (lastLines.size() > 2000) lastLines.erase(0, lastLines.find('\n', lastLines.size() - 1500) + 1);
    moment();
}
IOReturn acknowledgeSleepWakeNotification(void *)
{
    CHECK(stopped() && (leaving() || !world.supplies));             // asleep nothing feeds the port; before a restart goOn() looks
    if (acted == Sleep && !over) over = true, overAt = world.ms, startsThen = world.starts;
    return kIOReturnSuccess;
}
bool PE_parse_boot_argn(const char *name, void *value, size_t bytes)
{
    static const std::map<std::string, uint32_t> words = {{"baldur-usb", 2}, {"baldur-usb-port", 2}, {"baldur-usb-rails", 2}, {"baldur-usb-rest", 1}, {"baldur-usb-role", 2}, {"baldur-sleep", 3}};
    const auto found = words.find(name);
    if (found == words.end()) return false;
    memcpy(value, &found->second, bytes);
    return true;
}

uintptr_t usb_map(uint64_t pa, uint32_t) {return uintptr_t(pa);}
uint32_t ld32(uintptr_t at) {return at == kTestCore + 0x24 ? uint32_t(world.broken) << 12 : registers[at];}
void st32(uintptr_t at, uint32_t value) {registers[at] = value;}
void usb_pause(uint32_t us) {advance((us + 999) / 1000);}
void usb_flush(void) {moment();}

extern "C" {
bool baldur_screen_lit(void) {return world.lit;}
bool baldur_dp_live(void) {return false;}
int baldur_platform_usb_online(void) {return world.fed;}
bool baldur_usb_hid_rules(void) {return true;}
int baldur_usb_host_enter(void)
{
    CHECK(world.powered && world.stream && !world.device);
    advance(30);
    return world.host = true, 0;
}
void baldur_usb_host_leave(void) {CHECK(world.powered), advance(20), world.host = false;}
void baldur_usb_host_tend(uint32_t ms) {advance(ms);}
void baldur_usb_host_quiet(bool) {}
void baldur_usb_host_counts(BaldurUsbCounts *out) {*out = {};}
void baldur_usb_host_report(char *text, size_t size) {snprintf(text, size, "nothing");}
}
const char *baldur_usb_device(uintptr_t, uint32_t, bool (*wanted)(const DeviceLook &))
{
    CHECK(world.powered && world.stream && !world.host);
    world.device = true;
    const uint64_t from = world.ms;
    for (uint32_t n = 0; wanted({n, world.fed && world.ms - from > 900, 0}); ++n) advance(500), world.seen |= world.fed && world.ms - from > 900;
    world.device = false;
    return nullptr;
}

int main()
{
    plan = static_cast<Plan *>(mmap(nullptr, sizeof(Plan), PROT_READ | PROT_WRITE, MAP_ANON | MAP_SHARED, -1, 0));
    for (finding = true; finding; finding = false) {
        const pid_t child = fork();
        if (!child) break;
        int status = 0;
        if (waitpid(child, &status, 0) != child || status) return 1;
    }
    baldur_usb_start();
    work(nullptr, 0);
    fail("the thread came back");
}

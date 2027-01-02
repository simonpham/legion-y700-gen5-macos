// SPDX-License-Identifier: BSD-2-Clause-Patent
// A bench for finding out what draws power, on the running system: requests to the power controller and registers, by hand. Only with the boot word
// baldur-powerlab=1, never in an image for daily use: one wrong line stops the tablet (Gunyah's watchdog then restarts it into Android).
//
//   sysctl -w "debug.baldur_powerlab=COMMAND"; sysctl -n debug.baldur_powerlab        the second one reads the answer
//
//   vote NAME VALUE [OFFSET]    one request in the application processor's name; VALUE hexadecimal. A bus: 40000000 none, 60004001 the least.
//   list KIND                   the command database: 3 supplies (their levels), 4 regulators, 5 buses (unit, width)
//   read ADDRESS [COUNT]        registers, hexadecimal address, up to 64 words. A block without power or clock does not answer: that is a restart
//   write ADDRESS VALUE
//   wakes                       what woke the cores since this was last asked: interrupt lines, times a second
//   threads                     how often each kernel thread ran since this was last asked
//   flash MS                    the flash's link sleeps after so long without a command; 0: never
//   touch COMMAND VALUE         a setting for the touch controller's firmware (nvt_tell), hexadecimal: 7b 0|1 looks for pens, 76 0|1 reports faster, 11 0 sleeps
//   pmic PLACE REG [COUNT]      a power chip's registers, read only. PLACE: its address << 8 | peripheral, all hexadecimal
//   meter on|off|read           the power chips' own meter (PowerMeter.h): the power of each regulator since it was last read
//   who cx|memory               which processor asks for the main supply, or for the memory, and how much (SupplyVoters.h)
//   watch cx|chip|off|read      the always-on processor writes that down itself every second, in a sleep too; the log gets it after each sleep
//   sleep cx|aop stays|goes     one step of the deep sleep is left out (SupplyVoters.h): the main supply does not go off, or the always-on processor does not sleep
#include <IOKit/IOLib.h>
#include <libkern/libkern.h>
#include <string.h>
#include "BaldurPlatform.h"
#include "BaldurSwitch.h"
#include "BaldurWcnPower.h"
#include "PmicBus.h"
#include "PowerMeter.h"
#include "QcomAop.h"
#include "SupplyVoters.h"

extern "C" int native_ufs_ah8_control(int set, int value);
extern "C" size_t baldur_idle_wakes(char *out, size_t size);          // BaldurIdle.cpp
extern "C" int baldur_touch_tell(uint8_t command, uint8_t value) __attribute__((weak));     // BaldurTouch.cpp
extern "C" int boot_kthread_switches(char *out, unsigned size);       // BootUiTraceProbe.c

namespace {

constexpr size_t kAnswer = 4096;
constexpr uint32_t kDatabase = 0x81c60000, kDatabaseBytes = 0x20000, kMagic = 0x0c0330db;
char *gAnswer;
IOLock *gLock;
struct sysctl_oid gOid;

__attribute__((format(printf, 1, 2))) void say(const char *format, ...)
{
    const size_t at = strlen(gAnswer);
    va_list arguments;
    va_start(arguments, format);
    (void)vsnprintf(gAnswer + at, kAnswer - at, format, arguments);
    va_end(arguments);
}

void list(uint32_t kind)
{
    BaldurPlatformWindow db;
    if (!db.open(kDatabase, kDatabaseBytes) || db.rd(4) != kMagic) return say("no command database\n");
    auto half = [&](uint32_t at) { return db.rd(at & ~3u) >> (at & 2 ? 16 : 0) & 0xffff; };
    for (unsigned slave = 0; slave < 8; ++slave) {
        const uint32_t head = 8 + 16 * slave, id = half(head), table = 144 + half(head + 2), data = 144 + half(head + 4), count = half(head + 6);
        if (!id) break;
        if (id != kind) continue;
        for (uint32_t n = 0; n < count && table + 24 * n + 24 <= kDatabaseBytes; ++n) {
            const uint32_t at = table + 24 * n, words = half(at + 20) / 2, aux = data + half(at + 22);
            const uint32_t name[3] = {db.rd(at), db.rd(at + 4), 0};
            say("%s %x", reinterpret_cast<const char *>(name), db.rd(at + 16));
            for (uint32_t w = 0; w < words && w < 16 && aux + 2 * w + 2 <= kDatabaseBytes; ++w) say(" %u", half(aux + 2 * w));
            say("\n");
        }
    }
    db.close();
}

// The arbiter of the power chips on bus 0 (version 8), as in BaldurButtons.cpp: observer channels only read.
class PowerChips {
    BaldurPlatformWindow map_, owners_, observers_, own_;

public:
    bool open() { return map_.open(0x0c403000, 0x8000) && owners_.open(0x0c42a000, 0x8000) && observers_.open(0x0c4c0000, 0x40000); }
    ~PowerChips() { map_.close(), owners_.close(), observers_.close(), own_.close(); }
    int channel(uint32_t place, bool ours)
    {
        for (uint32_t n = 0; n < 0x2000; ++n)
            if (const uint32_t entry = map_.rd(4 * n); entry && (entry & 0x1fff) == place && (!ours || !(owners_.rd(4 * n) & 7))) return int(n);
        return -1;
    }
    bool read(int channel, uint32_t reg, uint8_t *to, uint32_t count)
    {
        for (uint32_t i = 0; i < count; ++i) {
            const baldur_pmic::Answer answer = baldur_pmic::exchange(BaldurPmicChannel{observers_, 0x20 * uint32_t(channel)}, baldur_pmic::read(uint8_t(reg + i)));
            if (!answer.ok()) return false;
            to[i] = uint8_t(answer.data);
        }
        return true;
    }
    bool write(int channel, uint32_t reg, uint8_t value)        // through the application processor's own channel
    {
        if (!own_.va && !own_.open(0x0c900000, 0x400000)) return false;
        return baldur_pmic::exchange(BaldurPmicChannel{own_, 0x200 * uint32_t(channel)}, baldur_pmic::write(uint8_t(reg)), value).ok();
    }
};

struct MeterLook {
    uint8_t config[baldur_meter::kConfigBytes], data[baldur_meter::kDataBytes];
    // nullptr: read. The sums belong together when none came while they were read.
    const char *read(PowerChips &chips, int setting, int sums)
    {
        using namespace baldur_meter;
        if (!chips.read(setting, kFirst, config, kConfigBytes)) return "its setting cannot be read";
        uint8_t count = 0, again = 1;
        for (unsigned tries = 0; tries < 5 && count != again; ++tries)
            if (!chips.read(sums, kFirst + 2, &count, 1) || !chips.read(sums, kFirst, data, kDataBytes) || !chips.read(sums, kFirst + 2, &again, 1))
                return "its sums cannot be read";
        return nullptr;
    }
};
// The meter counts on while all cores stand still, macOS's clock does not: this one does.
uint64_t awakeOrNotMs()
{
    uint64_t count, hz;
    __asm__ volatile("isb\n\tmrs %0, cntvct_el0\n\tmrs %1, cntfrq_el0" : "=r"(count), "=r"(hz));
    return count / (hz / 1000);
}

void meter(const char *what)
{
    using namespace baldur_meter;
    static MeterLook look;
    static uint8_t before[kDataBytes];
    static uint64_t readAt;
    PowerChips chips;
    if (!chips.open()) return say("the arbiter cannot be mapped\n");
    const int setting = chips.channel(0x0a0, false), sums = chips.channel(0x0a2, true);
    if (setting < 0 || sums < 0) return say("no meter: channels %d and %d\n", setting, sums);
    if (!strncmp(what, "on", 2) || !strncmp(what, "off", 3)) {
        const bool done = chips.write(sums, kSwitch, what[1] == 'n' ? 0x80 : 0) && chips.write(sums, kTrigger, 1);
        readAt = 0;
        return say("meter %s: %s\n", what, done ? "asked" : "REFUSED");
    }
    if (const char *wrong = look.read(chips, setting, sums)) return say("%s\n", wrong);
    const uint8_t (&config)[kConfigBytes] = look.config, (&now)[kDataBytes] = look.data;
    const uint64_t ms = awakeOrNotMs();
    const Setup s = setup(config);
    say("switch %02x, a sample every %u ms, %u uW a count, %llu ms since the last look; setting %02x %02x %02x %02x %02x %02x %02x %02x\n", now[0], s.period_ms, s.unit_uw,
        readAt ? ms - readAt : 0, config[0], config[1], config[2], config[3], config[4], config[5], config[6], config[7]);
    for (uint32_t i = 0; i < kChannels; ++i) {
        const int64_t power = readAt ? mean(sum(before, i), sum(now, i), s, ms - readAt) : -1;
        if (s.channel[i].regulator) say("%u %x %s %llx %lld uW\n", i, s.channel[i].regulator, s.channel[i].on ? "on" : "off", sum(now, i), power);
    }
    memcpy(before, now, sizeof before);
    readAt = ms;
}

// A line for the always-on processor, and 0x400 bytes that it wrote. nullptr: taken.
const char *tellAop(const char *text)
{
    static BaldurPlatformWindow ram, bell;
    if ((!ram.va && !ram.open(QCOM_AOP_RAM_PA, QCOM_AOP_RAM_BYTES)) || (!bell.va && !bell.open(QCOM_AOP_BELL_PA, QCOM_AOP_BELL_BYTES))) return "its mailbox cannot be mapped";
    const QcomAopWay way = {reinterpret_cast<volatile uint32_t *>(ram.va), reinterpret_cast<volatile uint32_t *>(bell.va), [] { IOSleep(1); }};
    return qcom_aop_tell(&way, text) == QcomAopTaken ? nullptr : "it did not take the question";
}
uint32_t gVoterWords[baldur_voters::kWords];
bool aopWords(uint64_t from)
{
    BaldurPlatformWindow window;
    if (!window.open(from, sizeof gVoterWords)) return false;
    for (unsigned n = 0; n < baldur_voters::kWords; ++n) gVoterWords[n] = window.rd(4 * n);
    window.close();
    return true;
}
bool gWatches;

void who(bool memory)
{
    using namespace baldur_voters;
    if (const char *const wrong = tellAop(memory ? kAskMemory : kAskCx)) return say("%s\n", wrong);
    Text out(gAnswer, kAnswer);
    if (!aopWords(kStats) || !(memory ? whoMemory(gVoterWords, out) : whoCx(gVoterWords, out))) say("no answer where it should be");
    say("\n");
}
void watch(const char *what)
{
    using namespace baldur_voters;
    const bool cx = !strncmp(what, "cx", 2), chip = !strncmp(what, "chip", 4);
    if (cx || chip || !strncmp(what, "off", 3)) {
        const char *const wrong = tellAop(cx ? kWatchCx : chip ? kWatchChip : kWatchOff);
        gWatches = !wrong && (cx || chip);
        return say("%s\n", wrong ? wrong : gWatches ? "it watches" : "it stops watching");
    }
    Text out(gAnswer, kAnswer);
    if (!aopWords(kRecord) || !record(gVoterWords, out)) say("it has written nothing down");
    say("\n");
}

void run(const char *line)
{
    char name[16] = "";
    unsigned long long address = 0;
    unsigned value = 0, more = 0, count = 0;
    gAnswer[0] = 0;
    if (sscanf(line, "vote %15s %x %x", name, &value, &more) >= 2) {
        const int result = baldur_rpmh_send(name, more, value);
        say("%s+%x = %x: %d\n", name, more, value, result);
    } else if (sscanf(line, "list %u", &value) == 1) {
        list(value);
    } else if (sscanf(line, "read %llx %u", &address, &more) >= 1 && !(address & 3)) {
        if (!more) more = 1;
        if (more > 64) more = 64;
        BaldurPlatformWindow window;
        const uint32_t inside = uint32_t(address & 0x3fff);
        if (!window.open(address - inside, 0x8000)) return say("cannot be mapped\n");
        for (unsigned n = 0; n < more; ++n) say("%s%08x", n % 8 ? " " : n ? "\n" : "", window.rd(inside + 4 * n));
        say("\n");
        window.close();
    } else if (sscanf(line, "write %llx %x", &address, &value) == 2 && !(address & 3)) {
        BaldurPlatformWindow window;
        const uint32_t inside = uint32_t(address & 0x3fff);
        if (!window.open(address - inside, 0x4000)) return say("cannot be mapped\n");
        const uint32_t was = window.rd(inside);
        window.wr(inside, value);
        say("%08x -> %08x\n", was, window.rd(inside));
        window.close();
    } else if (!strncmp(line, "wakes", 5)) {
        (void)baldur_idle_wakes(gAnswer, kAnswer);
    } else if (!strncmp(line, "threads", 7)) {
        if (boot_kthread_switches(gAnswer, kAnswer)) say("busy, ask again\n");
    } else if (sscanf(line, "flash %u", &value) == 1) {
        const int result = native_ufs_ah8_control(1, int(value));
        say("%d, now %d ms\n", result, native_ufs_ah8_control(0, 0));
    } else if (sscanf(line, "pmic %x %x %x", &value, &more, &count) >= 2 && more + (count ? count : 1) <= 0x100) {
        PowerChips chips;
        uint8_t bytes[0x100];
        if (!count) count = 1;
        const int channel = chips.open() ? chips.channel(value, false) : -1;
        if (channel < 0 || !chips.read(channel, more, bytes, count)) return say("channel %d: no answer\n", channel);
        for (unsigned n = 0; n < count; ++n) say("%s%02x", !n ? "" : n % 16 ? " " : "\n", bytes[n]);
        say("\n");
    } else if (sscanf(line, "touch %x %x", &value, &more) == 2 && value <= 0xff && more <= 0xff) {
        say("%d\n", baldur_touch_tell ? baldur_touch_tell(uint8_t(value), uint8_t(more)) : -1);
    } else if (!strncmp(line, "who ", 4)) {
        who(line[4] == 'm');
    } else if (!strncmp(line, "sleep ", 6)) {                             // "sleep cx stays": one step of the deep sleep is left out
        const char *const text = baldur_voters::leave(line + 6), *const wrong = text ? tellAop(text) : "no such step";
        say("%s\n", wrong ? wrong : text);
    } else if (!strncmp(line, "watch ", 6)) {
        watch(line + 6);
    } else if (!strncmp(line, "meter ", 6)) {
        meter(line + 6);
    } else {
        say("not understood: %s\n", line);
    }
    IOLog("BALDUR PowerLab: %s -> %.160s\n", line, gAnswer);
}

int handle SYSCTL_HANDLER_ARGS
{
    (void)arg1, (void)arg2, (void)oidp;
    char line[128] = "";
    IOLockLock(gLock);
    int error = SYSCTL_OUT(req, gAnswer, strlen(gAnswer) + 1);
    if (!error && req->newptr) {
        if (!baldur_switch::mayTurn()) error = EPERM;
        else if (req->newlen >= sizeof line) error = EINVAL;
        else if (!(error = SYSCTL_IN(req, line, req->newlen))) run(line);
    }
    IOLockUnlock(gLock);
    return error;
}

}  // namespace

// For BaldurSleep.cpp, on a thread: the last thing before all cores stop, and the first one when they run again. The log gets what each supply took between.
extern "C" void baldur_power_lab_sleep(bool over)
{
    using namespace baldur_meter;
    static MeterLook before, after;
    static uint64_t from;
    if (!gLock) return;
    if (over && gWatches) {
        char held[320];
        baldur_voters::Text out(held, sizeof held);
        IOLockLock(gLock);
        const bool there = aopWords(baldur_voters::kRecord) && baldur_voters::record(gVoterWords, out);
        IOLockUnlock(gLock);
        IOLog("BALDUR PowerLab: the sleep as the always-on processor saw it: %s\n", there ? held : "nothing written down");
    }
    PowerChips chips;
    const int setting = chips.open() ? chips.channel(0x0a0, false) : -1, sums = setting < 0 ? -1 : chips.channel(0x0a2, true);
    const char *const wrong = sums < 0 ? "there is no meter" : (over ? after : before).read(chips, setting, sums);
    const uint64_t now = awakeOrNotMs(), ms = now - from;
    if (wrong || !over) {
        from = wrong ? 0 : now;
        if (wrong) IOLog("BALDUR PowerLab: the sleep is not metered: %s\n", wrong);
        return;
    }
    if (!from) return;
    const Setup s = setup(after.config);
    char line[400];
    int64_t all = 0;
    size_t at = 0;
    line[0] = 0;
    for (uint32_t i = 0; i < kChannels && at < sizeof line - 24; ++i) {
        const int64_t power = s.channel[i].on ? mean(sum(before.data, i), sum(after.data, i), s, ms) : -1;
        if (power < 0) continue;
        all += power;
        const char *const name = supply(s.channel[i].regulator);
        at += size_t(name ? snprintf(line + at, sizeof line - at, " %s %lld.%lld", name, power / 1000, power / 100 % 10)
                          : snprintf(line + at, sizeof line - at, " %x %lld.%lld", s.channel[i].regulator, power / 1000, power / 100 % 10));
    }
    IOLog("BALDUR PowerLab: asleep for %llu ms, mW: %lld in all:%s%s\n", ms, all / 1000, line, after.data[0] & 0x80 ? "" : " (the meter is OFF: \"meter on\")");
    from = 0;
}

void baldur_platform_power_lab(uint32_t)
{
    gAnswer = static_cast<char *>(IOMallocZeroData(kAnswer));
    gLock = IOLockAlloc();
    if (!gAnswer || !gLock) return;
    gOid.oid_parent = &sysctl__debug_children;
    gOid.oid_number = OID_AUTO;
    gOid.oid_kind = int(CTLTYPE_STRING | CTLFLAG_RW | CTLFLAG_LOCKED | CTLFLAG_OID2 | CTLFLAG_ANYBODY);
    gOid.oid_name = "baldur_powerlab";
    gOid.oid_handler = handle;
    gOid.oid_fmt = "A";
    gOid.oid_descr = "a bench for tests only: see BaldurPowerLab.cpp";
    gOid.oid_version = SYSCTL_OID_VERSION;
    sysctl_register_oid(&gOid);
    IOLog("BALDUR PowerLab: on. This image is for tests, not for daily use\n");
}

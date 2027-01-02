// SPDX-License-Identifier: BSD-2-Clause-Patent
// The power key and the two volume keys as one HID consumer-control device.
//   Power        PMK8850's power-on block (PMIC bus 0, address 0, 0x1300), status bit 7
//   Volume down  the same block's "resin" input, status bit 6 (on iceland's tablet this is volume up)
//   Volume up    TLMM gpio101, low while pressed (iceland: a PMIC gpio, volume down)
// hwinfo/live.dts: qcom,pmk8850@0/pon_hlos@1300 with pwrkey (code 0x74) and resin (code 0x72); soc/gpio_keys/vol_up (code 0x73,
// gpio 101 active low) with its pin state "input-enable, bias-pull-up".
//
// The keys are looked at 20 times a second, 50 times while in use. No interrupt: the PMIC arbiter's is one line for every peripheral of
// that bus. The PMIC is only read, through the arbiter's observer channel of that one block; no PMIC register is ever written.
//
// Level 1 logs the presses and publishes nothing. Level 2 publishes the device (package/BaldurTouch/BaldurHidDevice.cpp), and a short press of
// the power key switches the screen (PowerKey.h, BaldurScreen.cpp).
// The PMIC's own long-press reset stays as the firmware set it.
// baldur-power-report=<ms>: how long macOS sees a long press at least (PowerKey.h; 420 without it). For tests baldur_platform_press() holds keys
// down without a finger; the PMIC knows nothing of that, so it cannot force the power off.
// baldur-key-picture=1, debug.baldur_key_picture: power and volume down together take a picture of the screen (KeyPair.h). This driver only tells
// (BaldurPictures at the backlight's service, which our programs listen to); the on-screen keyboard types macOS's own shortcut for it.
//
// Register use and the 420 ms press from iceland's package/power/IcelandButtonsProbe.cpp.
#include "BaldurPlatform.h"
#include "BaldurHidDevice.h"
#include "PmicBus.h"
#include "BaldurSwitch.h"
#include "Patience.h"
#include "KeyPair.h"
#include <IOKit/IOBufferMemoryDescriptor.h>

namespace {

// spmi@c400000 (arbiter version 8): core, channel map, channel owners, observer channels (0x20 bytes each for execution environment 0).
constexpr uint64_t kCore = 0x0c400000, kMap = 0x0c403000, kOwners = 0x0c42a000, kObservers = 0x0c4c0000, kPin = 0x0f165000;
constexpr uint32_t kChannels = 0x2000, kPonBlock = 0x013;                      // PMIC address 0, peripheral 0x13
constexpr uint8_t kRegType = 0x04, kRegSubtype = 0x05, kRegLevels = 0x10;
constexpr uint8_t kPonPower = 1u << 7, kPonResin = 1u << 6;
using baldur_buttons::kPower, baldur_buttons::kVolumeUp, baldur_buttons::kVolumeDown;     // the report's bits

// Consumer control: three keys, five bits of padding.
const uint8_t kDescriptor[] = {0x05, 0x0c, 0x09, 0x01, 0xa1, 0x01, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x03, 0x09, 0x30,
                               0x09, 0xe9, 0x09, 0xea, 0x81, 0x02, 0x95, 0x05, 0x81, 0x01, 0xc0};

BaldurPlatformWindow gPon, gVolume;
uint32_t gLevel;
baldur::Patience gPonPatience(100, 1000, 1000);       // no other key wakes the screen
bool gUsePon, gUsePin;
uint64_t gPressedUntil;     // ms; by baldur_platform_press
uint8_t gPressed;
uint32_t gPicture;          // debug.baldur_key_picture
sysctl_oid gPictureOid;

bool readPon(uint8_t reg, uint8_t *value)
{
    const baldur_pmic::Answer answer = baldur_pmic::exchange(BaldurPmicChannel{gPon, 0}, baldur_pmic::read(reg));
    if (answer.ok()) *value = uint8_t(answer.data);
    return answer.ok();
}

void findPon()
{
    BaldurPlatformWindow core, map, owners;
    uint32_t version = 0, channels = 0, owner = 0;
    int channel = -1;
    if (core.open(kCore, 0x3000) && map.open(kMap, 4 * kChannels) && owners.open(kOwners, 4 * kChannels)) {
        version = core.rd(0);
        channels = core.rd(4) & 0x1fff;
        if (version >= 0x80000000u && version < 0x90000000u)
            for (uint32_t n = 0; n < channels; ++n) {
                const uint32_t word = map.rd(4 * n);
                if ((word & 0x1fff) != kPonBlock) continue;
                const uint32_t who = owners.rd(4 * n) & 7;
                if (channel >= 0 && (who || !owner)) continue;   // the first one, unless a later one is ours
                channel = int(n);
                owner = who;
            }
    }
    core.close();
    map.close();
    owners.close();
    uint8_t type = 0, subtype = 0, levels = 0;
    const bool read = channel >= 0 && gPon.open(kObservers + 0x20 * uint64_t(channel), 0x20) && readPon(kRegType, &type) &&
                      readPon(kRegSubtype, &subtype) && readPon(kRegLevels, &levels);
    gUsePon = read && type == 0x01 && subtype == 0x09;
    BP_LOG("buttons: PMIC arbiter %#x with %u channels, power-on block on channel %d (owner %u): type %#x/%#x, levels %#x%s", version, channels,
           channel, owner, type, subtype, levels, gUsePon ? "" : "; power and volume down are OFF");
}

void findPin()
{
    if (!gVolume.open(kPin, 0x1000)) {
        BP_LOG("buttons: gpio101 not mapped");
        return;
    }
    const uint32_t before = gVolume.rd(0);
    gUsePin = !(before & 0x3c) && !(before & 1u << 9);   // plain gpio, not driven
    if (gUsePin && gLevel >= 2 && (before & 3) != 3) gVolume.wr(0, before | 3);   // the pull-up of its pin state, nothing else
    BP_LOG("buttons: gpio101 setting %#x -> %#x, level %u%s", before, gVolume.rd(0), gVolume.rd(4) & 1, gUsePin ? "" : "; volume up is OFF");
}

uint8_t look()
{
    uint8_t keys = gUsePin && !(gVolume.rd(4) & 1) ? kVolumeUp : 0, levels = 0;
    const uint64_t now = baldur_platform_ms();
    if (now < __atomic_load_n(&gPressedUntil, __ATOMIC_ACQUIRE)) keys |= __atomic_load_n(&gPressed, __ATOMIC_RELAXED);
    if (!gUsePon || !gPonPatience.ask(now)) return keys;
    const bool answered = readPon(kRegLevels, &levels);
    if (answered && levels & kPonPower) keys |= kPower;
    if (answered && levels & kPonResin) keys |= kVolumeDown;
    switch (gPonPatience.heard(answered, now)) {
    case baldur::Patience::News::Silent: BP_LOG("buttons: the PMIC does not answer, power and volume down do nothing; asked once a second"); break;
    case baldur::Patience::News::Back: BP_LOG("buttons: the PMIC answers again"); break;
    default: break;
    }
    return keys;
}

int pictureSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    uint32_t wanted;
    int changed;
    const int error = baldur_switch::number(oid, request, __atomic_load_n(&gPicture, __ATOMIC_RELAXED), 0, 1, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&gPicture, wanted, __ATOMIC_RELAXED);
    return error;
}

// The class is made by the touch driver as well, and making it twice at the same moment is not possible: give it the time it needs.
void waitForClass()
{
    const OSSymbol *name = OSSymbol::withCString("BaldurHidDevice");
    for (unsigned waited = 0; name && waited < 30000 && !OSMetaClass::getMetaClassWithName(name); waited += 250) IOSleep(250);
    OSSafeReleaseNULL(name);
    IOSleep(250);
}

void keyThread(void *, wait_result_t)
{
    IOService *device = nullptr;
    IOBufferMemoryDescriptor *report = nullptr;
    if (gLevel >= 2) {
        waitForClass();
        BaldurHidConfig config = {};
        config.transport = "SPMI";
        config.manufacturer = "BALDUR";      // not Apple's name: Apple's own drivers would take the device
        config.product = "TB323FU Buttons";
        config.vendorId = 0x1af4;
        config.productId = 0x5042;
        config.locationId = 0x42544e53;
        config.primaryUsagePage = 0x0c;
        config.primaryUsage = 0x01;
        config.reportDescriptor = kDescriptor;
        config.reportDescriptorLen = sizeof kDescriptor;
        IOService *platform = IOService::getPlatform();
        device = platform ? baldur_hid_create_device(platform, &config) : nullptr;
        report = IOBufferMemoryDescriptor::withCapacity(1, kIODirectionOut, false);
        BP_LOG("buttons: HID device %s", device && report ? "published" : "FAILED, only watching");
        // The keyboard that package/BaldurDesktop/osk/BaldurLock.m makes for the lock screen: like these buttons it needs to be told to the event driver,
        // or its reports go nowhere.
        (void)baldur_hid_register_event_driver_match(0x1209, 0x0700, false);
        if (report) report->setLength(1);
    }
    uint8_t seen = look(), sent = 0, ignored = seen;   // a key that is down from the start counts after it was released once
    if (ignored) BP_LOG("buttons: down from the start, ignored until released: %#x", ignored);
    uint64_t usedMs = baldur_platform_ms();
    baldur_buttons::PowerKey power;
    baldur_buttons::KeyPair pair;
    uint32_t pictures = 0;
    (void)PE_parse_boot_argn("baldur-power-report", &power.reportMs, sizeof power.reportMs);
    if (power.reportMs < baldur_buttons::kReportMs || power.reportMs > baldur_buttons::kReportMost) power.reportMs = baldur_buttons::kReportMs;
    BP_LOG("buttons: a power key held for %u ms is macOS's, for %u ms at least", baldur_buttons::kLongPressMs, power.reportMs);
    uint32_t told = 0, errors = 0, met = 1;
    for (;;) {
        IOSleep(sent || power.busy() || baldur_platform_ms() - usedMs < 10000 ? 20 : 50);
        uint8_t raw = look();
        if (const uint32_t waits = baldur_pmic_waits; waits >= met) {
            BP_LOG("buttons: %u commands to the power chips had to wait for another driver's", waits);
            met = waits < 4 ? 4 : 4 * waits;
        }
        if (raw != seen) {
            IOSleep(10);
            if (look() != raw) continue;   // still bouncing
            seen = raw;
            if (++told <= 40)
                BP_LOG("buttons: %s%s%s%s", raw & kPower ? "power " : "", raw & kVolumeUp ? "volume-up " : "", raw & kVolumeDown ? "volume-down " : "",
                       raw ? "down" : "all released");
        }
        const uint64_t now = baldur_platform_ms();
        if (seen) usedMs = now;
        ignored &= seen;
        uint8_t keys = seen & ~ignored;
        if (gLevel >= 2) {
            using Act = baldur_buttons::PowerKey::Act;
            const auto step = pair.update(keys, __atomic_load_n(&gPicture, __ATOMIC_RELAXED) && baldur_screen_lit(), now);
            keys = step.keys;
            if (step.picture) {
                power.forget();
                baldur_backlight_tell("BaldurPictures", ++pictures);
                if (pictures <= 40) BP_LOG("buttons: power and volume down, picture %u", pictures);
            }
            const Act act = power.update(keys & kPower, now);
            if (act == Act::Long) baldur_platform_screen_on();
            if ((act == Act::Short && baldur_platform_screen_key()) || baldur_platform_screen_wake_asked()) power.tap(now);
            keys = uint8_t((keys & ~kPower) | (power.reported() ? kPower : 0));
        }
        if (keys == sent) continue;
        if (device && report) {
            *static_cast<uint8_t *>(report->getBytesNoCopy()) = keys;
            const IOReturn rc = baldur_hid_handle_report(device, report, 0, 0);
            if (rc != kIOReturnSuccess) {   // tried again on the next look: a key must not stay down in macOS
                if (++errors <= 5) BP_LOG("buttons: report error %#x", rc);
                continue;
            }
        }
        sent = keys;
    }
}

}  // namespace

// For tests, in the context of the program that asks (setProperties() of the backlight's service; Y700 --tell). The power key may be pressed by whoever may turn a
// switch. With volume down it is a picture of everything on the screen, and macOS gives one only to programs that its owner has allowed it: so that is root's.
extern "C" bool baldur_platform_press(uint32_t ms, bool withVolume)
{
    if (gLevel < 2 || !ms || ms > 5000 || !(withVolume ? baldur_switch::isRoot() : baldur_switch::mayTurn())) return false;
    BP_LOG("buttons: the power key%s as if held for %u ms", withVolume ? " and volume down" : "", ms);
    __atomic_store_n(&gPressed, withVolume ? baldur_buttons::kPictureKeys : kPower, __ATOMIC_RELAXED);
    __atomic_store_n(&gPressedUntil, baldur_platform_ms() + ms, __ATOMIC_RELEASE);
    return true;
}

void baldur_platform_buttons(uint32_t level)
{
    gLevel = level;
    (void)PE_parse_boot_argn("baldur-key-picture", &gPicture, sizeof gPicture);
    gPicture = gPicture == 1;
    if (level >= 2)
        baldur_switch::publish(gPictureOid, "baldur_key_picture", pictureSysctl, "Power and volume down together take a picture of the screen: 0 off, 1 on",
                               baldur_switch::Who::Screen);
    findPon();
    findPin();
    if (gUsePon || gUsePin) (void)baldur_platform_thread(keyThread, "baldur-buttons");
    if (level >= 2) baldur_platform_lid();
}

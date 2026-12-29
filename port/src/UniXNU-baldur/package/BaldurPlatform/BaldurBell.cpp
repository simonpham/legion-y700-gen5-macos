// SPDX-License-Identifier: BSD-2-Clause-Patent
// The doorbell between the chip's processors, for the drivers that talk to one of them (Bells.h). Without it each of them has to look into the shared
// memory again and again: the sound thread 481 times a second while a stream runs, the battery's 20 times (debug.baldur_wakers, 29 December 2026).
//   baldur-bell=1   on. sysctl debug.baldur_bells: how often each processor has rung
// hwinfo/live.dts: qcom,ipcc@1106000, interrupts <0 246 4>.
#include <IOKit/IOLib.h>
#include <pexpert/pexpert.h>
#include "../Nap.h"
#include "BaldurPlatform.h"
#include "BaldurSwitch.h"
#include "Bells.h"

extern "C" IOReturn armcpu_spi_attach(uint32_t intid, bool edge, void (*handler)(void *), void *context, uint32_t *readback, uint64_t *router);
extern "C" IOReturn armcpu_spi_mask(uint32_t intid, bool masked);

namespace {

constexpr uint64_t kBase = 0x01106000;
constexpr uint32_t kIntid = 32 + 246;
enum State : uint32_t { New, Opening, On, Off };

struct Io {
    BaldurPlatformWindow window;
    uint32_t rd(uint32_t at) const { return window.rd(at); }
    void wr(uint32_t at, uint32_t value) const { window.wr(at, value); }
} gIo;
baldur_bell::Bells<6> gBells;
volatile uint32_t gState = New;
IOLock *gLock;
struct sysctl_oid gOid;

void rings(void *)
{
    gBells.answer(gIo, [](void *news) { baldur_news(static_cast<volatile uint32_t *>(news)); });
}

int bellsSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[240];
    size_t n = 0;
    for (uint32_t i = 0; i < __atomic_load_n(&gBells.count, __ATOMIC_ACQUIRE); ++i)
        n += scnprintf(text + n, sizeof text - n, "%u:%u ", gBells.who[i].client, __atomic_load_n(&gBells.who[i].rang, __ATOMIC_RELAXED));
    n += scnprintf(text + n, sizeof text - n, "strangers %u, stuck %u", gBells.strangers, gBells.stuck);
    return SYSCTL_OUT(request, text, n + 1);
}

bool open()
{
    uint32_t wanted = 0;
    if (!PE_parse_boot_argn("baldur-bell", &wanted, sizeof wanted) || !wanted) return false;
    if (!(gLock = IOLockAlloc()) || !gIo.window.open(kBase, 0x1000)) return false;
    const uint32_t config = gIo.rd(baldur_bell::kConfig);
    if (config == ~0u) return false;
    if (config & baldur_bell::kClearsWhenRead) gIo.wr(baldur_bell::kConfig, config & ~baldur_bell::kClearsWhenRead);
    uint32_t readback = 0;
    uint64_t router = 0;
    const IOReturn attached = armcpu_spi_attach(kIntid, false, rings, nullptr, &readback, &router);
    BP_LOG("doorbell: configuration %#x, interrupt %u: %#x", config, kIntid, attached);
    if (attached != kIOReturnSuccess) return false;
    (void)armcpu_spi_mask(kIntid, false);
    baldur_switch::publishText(gOid, "baldur_bells", bellsSysctl, "how often each processor of the chip has rung (3 sound, 13 battery)");
    return true;
}

}  // namespace

extern "C" bool baldur_bell_listen(uint32_t client, uint32_t signals, volatile uint32_t *news)
{
    uint32_t now = New;
    if (__atomic_compare_exchange_n(&gState, &now, uint32_t(Opening), false, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE))
        __atomic_store_n(&gState, uint32_t(now = open() ? On : Off), __ATOMIC_RELEASE);
    for (; now == Opening; now = __atomic_load_n(&gState, __ATOMIC_ACQUIRE)) IOSleep(1);
    if (now != On) return false;
    IOLockLock(gLock);
    const bool taken = gBells.listen(gIo, client, signals, const_cast<uint32_t *>(news));
    IOLockUnlock(gLock);
    return taken;
}

extern "C" uint32_t baldur_bell_rang(uint32_t client) { return __atomic_load_n(&gState, __ATOMIC_ACQUIRE) == On ? gBells.rang(client) : 0; }

// The next system finds the doorbell as it was: nothing of ours is let through.
void baldur_bell_off(void)
{
    if (__atomic_exchange_n(&gState, uint32_t(Off), __ATOMIC_ACQ_REL) != On) return;
    (void)armcpu_spi_mask(kIntid, true);
    gBells.off(gIo);
}

// SPDX-License-Identifier: BSD-2-Clause-Patent
// Switches of a running system, and debug.baldur_gpu_clock to read what the clock does and what the heat allows. Two switches to compare power and smoothness without a new start (docs/baldur-idle.md, "Heat"), one for the hang rule:
//   debug.baldur_gpu_floors   0 to 2, see GpuClock.h; the boot word baldur-gpu-floors sets it at the start
//   debug.baldur_gpu_dark     1 the GPU stops asking for the panel's share of the memory while no picture is shown; the boot word baldur-gpu-dark
//   debug.baldur_gpu_turn     1 the GPU turns the pictures (only with baldur-gpu-turn on the boot line), 0 the processors do
//   debug.baldur_gpu_hang_rule 0 or 2, see BaldurGpuHang.h; the boot word baldur-gpuhang-mode sets it at the start
//   debug.baldur_gpu_order    1 programs' jobs wait until the GPU has almost run out of work, see JobOrder.h; 2 judges a job by those of its program with
//                             commands of the same length; the boot word baldur-gpu-order. What came of it since the switch was written last: debug.baldur_gpu_waits
#include <IOKit/IOLib.h>
#include <pexpert/pexpert.h>
#include "../BaldurPlatform/BaldurSwitch.h"
#include "BaldurGpuHang.h"
#include "GpuClock.h"

extern "C" {
volatile uint32_t baldur_gpu_floors;
volatile uint32_t baldur_gpu_dark;
extern volatile uint32_t baldur_gputurn_paused;             // BaldurGpuTurn.inc
extern volatile uint32_t baldur_gpu_hang_rule;              // BaldurGpuHang.inc
extern volatile uint32_t baldur_gpu_order;                  // BaldurJobOrder.inc
extern volatile uint32_t baldur_surface_lock;               // BaldurSurfaceWrites.inc
extern int baldur_surface_lock_text(char *out, uint32_t bytes);
extern uint32_t baldur_gpu_dark_woken(void);                // IcelandGpuPower.cpp, DarkRest.h
void baldur_gpu_order_set(uint32_t on);
int baldur_gpu_order_text(char *out, uint32_t bytes);
}

namespace {

int floorsSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, baldur_gpu_floors, 0, 2, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&baldur_gpu_floors, wanted, __ATOMIC_RELAXED);
    return error;
}

int darkSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, baldur_gpu_dark, 0, 1, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&baldur_gpu_dark, wanted, __ATOMIC_RELAXED);
    return error;
}

int turnSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, !baldur_gputurn_paused, 0, 1, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&baldur_gputurn_paused, !wanted, __ATOMIC_RELAXED);
    return error;
}

int hangSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, baldur_gpu_hang_rule, BGH_MODE_OLD, BGH_MODE_STILL, &wanted, &changed, 1u << 1);
    if (!error && changed) __atomic_store_n(&baldur_gpu_hang_rule, wanted, __ATOMIC_RELAXED);
    return error;
}

int clockSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    baldur_gpu_clock::Live live = {};
    baldur_gpu_clock_now(&live);
    char text[256];
    int length = baldur_gpu_clock::tell(live, text, sizeof text, snprintf);
    if (length < int(sizeof text)) length += snprintf(text + length, sizeof text - size_t(length), "; %u times woken by a job on a dark panel", baldur_gpu_dark_woken());
    return SYSCTL_OUT(request, text, size_t(length < int(sizeof text) ? length : int(sizeof text) - 1) + 1);
}

int orderSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, baldur_gpu_order, 0, 2, &wanted, &changed);
    if (!error && changed) baldur_gpu_order_set(wanted);
    return error;
}

int waitsSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[320];
    const int length = baldur_gpu_order_text(text, sizeof text);
    return SYSCTL_OUT(request, text, size_t(length < int(sizeof text) ? length : int(sizeof text) - 1) + 1);
}

int surfaceSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error = baldur_switch::number(oid, request, baldur_surface_lock, 0, 1, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&baldur_surface_lock, wanted, __ATOMIC_RELAXED);
    return error;
}

int locksSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[256];
    const int length = baldur_surface_lock_text(text, sizeof text);
    return SYSCTL_OUT(request, text, size_t(length < int(sizeof text) ? length : int(sizeof text) - 1) + 1);
}

struct sysctl_oid gFloorsOid, gDarkOid, gTurnOid, gHangOid, gClockOid, gOrderOid, gWaitsOid, gSurfaceOid, gLocksOid;

}  // namespace

void baldur_gpu_clock_start()
{
    uint32_t floors = 0;
    if (PE_parse_boot_argn("baldur-gpu-floors", &floors, sizeof floors) && floors <= 2) baldur_gpu_floors = floors;
    baldur_switch::publish(gFloorsOid, "baldur_gpu_floors", floorsSysctl, "The GPU's clock while something moves: 0 as always, 1 lower, 2 by the work alone",
                           baldur_switch::Who::Screen);
    uint32_t dark = 0;
    if (PE_parse_boot_argn("baldur-gpu-dark", &dark, sizeof dark) && dark <= 1) baldur_gpu_dark = dark;
    baldur_switch::publish(gDarkOid, "baldur_gpu_dark", darkSysctl, "While no picture is shown: 0 the GPU asks for the panel's memory speed too, 1 only for its own",
                           baldur_switch::Who::Screen);
    baldur_switch::publish(gTurnOid, "baldur_gpu_turn", turnSysctl, "Who turns the pictures: 1 the GPU, with baldur-gpu-turn on the boot line, 0 the processors",
                           baldur_switch::Who::Root);
    uint32_t rule = 0;
    if (PE_parse_boot_argn("baldur-gpuhang-mode", &rule, sizeof rule) && (rule == BGH_MODE_BUSY || rule == BGH_MODE_STILL)) baldur_gpu_hang_rule = rule;
    baldur_switch::publish(gHangOid, "baldur_gpu_hang_rule", hangSysctl, "When a job of the GPU counts as hung: 0 after 0.5 to 1.5 s, 2 after 10 s while the GPU works, "
                           "3 as 2 but after 2 s in which nothing runs in it",
                           baldur_switch::Who::Screen);
    uint32_t order = 0;
    if (PE_parse_boot_argn("baldur-gpu-order", &order, sizeof order) && order <= 2) baldur_gpu_order_set(order);
    baldur_switch::publish(gOrderOid, "baldur_gpu_order", orderSysctl, "1, 2: programs' jobs wait until the GPU has almost run out of work, so the desktop's come soon; 2 judges them by jobs like them",
                           baldur_switch::Who::Screen);
    baldur_switch::publishText(gWaitsOid, "baldur_gpu_waits", waitsSysctl, "How long programs' jobs waited for that, and the desktop's took, since baldur_gpu_order was written last");
    uint32_t locks = 0;
    if (PE_parse_boot_argn("baldur-surface-lock", &locks, sizeof locks) && locks <= 1) baldur_surface_lock = locks;
    baldur_switch::publish(gSurfaceOid, "baldur_surface_lock", surfaceSysctl, "1: IOSurfaceLock waits for the GPU, so a program's job counts as scheduled at once",
                           baldur_switch::Who::Screen);
    baldur_switch::publishText(gLocksOid, "baldur_surface_locks", locksSysctl, "What the GPU wrote into shared pictures and who waited for it (package/adreno840/BaldurSurfaceWrites.inc)");
    baldur_switch::publishText(gClockOid, "baldur_gpu_clock", clockSysctl, "The GPU's clock, what the heat allows, temperatures, and totals for an average");
    if (baldur_gpu_floors) IOLog("iceland-gpu: clock floors %u: %u MHz while something moves\n", baldur_gpu_floors, baldur_gpu_clock::rule(baldur_gpu_floors).floorMHz);
}

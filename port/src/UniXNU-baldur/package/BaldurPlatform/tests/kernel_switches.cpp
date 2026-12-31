// SPDX-License-Identifier: BSD-2-Clause-Patent
// The kernel's side of the switches: the graphics chip's (adreno840/GpuClock.cpp, the real file) through BaldurSwitch.h, turned by root, by the
// user at the screen and by a stranger. And every entry of the menu's "Try Out" must be a switch that some driver publishes for the user at the screen.
// Run by kernel_switches.sh, which makes the kernel's headers out of the torch's mock.
#include "mock_kernel.h"
#include <map>
#include <string>
#include "../../adreno840/GpuClock.cpp"
#include "../../BaldurDesktop/menu/TrySwitches.h"

extern "C" {
volatile uint32_t baldur_gputurn_paused, baldur_gpu_hang_rule, baldur_gpu_order;
void baldur_gpu_order_set(uint32_t on) { baldur_gpu_order = on; }
int baldur_gpu_order_text(char *out, uint32_t bytes) { return snprintf(out, bytes, "order %u: tells", baldur_gpu_order); }
volatile uint32_t baldur_surface_lock;
int baldur_surface_lock_text(char *out, uint32_t bytes) { return snprintf(out, bytes, "locks %u", baldur_surface_lock); }
uint32_t baldur_gpu_dark_woken(void) { return 3; }
}
sysctl_oid_list sysctl__debug_children;
static std::map<std::string, sysctl_oid *> gThere;
static bool gRoot, gConsole;
static int bad, gLines;
void IOLog(const char *, ...) { ++gLines; }
bool PE_parse_boot_argn(const char *, void *, int) { return false; }
void baldur_gpu_clock_now(baldur_gpu_clock::Live *live) { live->mhz = 902; }
IOReturn IOUserClient::clientHasPrivilege(void *, const char *name) { return (!strcmp(name, "root") ? gRoot : gConsole) ? kIOReturnSuccess : kIOReturnNotPrivileged; }
void sysctl_register_oid(sysctl_oid *oid) { gThere[oid->oid_name] = oid; }
int sysctl_io_number(sysctl_req *request, long long now, size_t, void *value, int *changed)
{
    request->out = now;
    *changed = request->newptr;
    if (request->newptr) {
        const uint32_t v = uint32_t(request->value);
        memcpy(value, &v, 4);
    }
    return 0;
}
static void is(const char *what, long long got, long long want) { if (got != want) { printf("BAD %s: %lld instead of %lld\n", what, got, want); ++bad; } }
// As the kernel does it: without CTLFLAG_ANYBODY only root comes as far as the handler.
static int turn(const char *name, long long to)
{
    sysctl_oid *oid = gThere.at(name);
    if (!gRoot && !(oid->oid_kind & CTLFLAG_ANYBODY)) return EPERM;
    sysctl_req r = {true, to, 0, {}};
    return oid->oid_handler(oid, nullptr, 0, &r);
}
static long long shows(const char *name)
{
    sysctl_req r = {false, 0, -1, {}};
    return gThere.at(name)->oid_handler(gThere.at(name), nullptr, 0, &r) ? -1 : r.out;
}
int main(int argc, char **argv)
{
    baldur_gpu_clock_start();
    is("switches", (long long)gThere.size(), 9);
    const char *floors = "baldur_gpu_floors", *hang = "baldur_gpu_hang_rule", *turns = "baldur_gpu_turn";
    is("a stranger", turn(floors, 1), EPERM), is("stays", baldur_gpu_floors, 0), is("a stranger reads", shows(floors), 0);
    gConsole = true;
    const int before = gLines;
    is("the user at the screen", turn(floors, 1), 0), is("taken", baldur_gpu_floors, 1), is("told", shows(floors), 1), is("in the log", gLines - before, 1);
    is("again the same", turn(floors, 1), 0), is("not in the log", gLines - before, 1);
    is("too high", turn(floors, 3), EINVAL), is("negative", turn(floors, -1), EINVAL), is("stays at 1", baldur_gpu_floors, 1), is("no line", gLines - before, 1);
    is("the hang rule", turn(hang, 2), 0), is("taken", baldur_gpu_hang_rule, 2), is("1 is no rule", turn(hang, 1), EINVAL), is("stays", baldur_gpu_hang_rule, 2);
    is("the one with the counters", turn(hang, 3), 0), is("taken", baldur_gpu_hang_rule, 3), is("4 is no rule", turn(hang, 4), EINVAL), is("stays at 3", baldur_gpu_hang_rule, 3);
    is("the order of the jobs", turn("baldur_gpu_order", 1), 0), is("taken", baldur_gpu_order, 1), is("3 is no order", turn("baldur_gpu_order", 3), EINVAL);
    sysctl_req waits = {};
    is("its text", gThere.at("baldur_gpu_waits")->oid_handler(nullptr, nullptr, 0, &waits), 0), is("told", strcmp(waits.text, "order 1: tells"), 0);
    sysctl_req clock = {};
    is("the clock, a text", gThere.at("baldur_gpu_clock")->oid_handler(nullptr, nullptr, 0, &clock), 0), is("told", strncmp(clock.text, "902 MHz,", 8), 0);
    is("back", turn(hang, 0), 0), is("taken back", baldur_gpu_hang_rule, 0);
    is("root's own", turn(turns, 0), EPERM), is("stays", baldur_gputurn_paused, 0);
    gConsole = false, gRoot = true;
    is("root", turn(turns, 0), 0), is("paused", baldur_gputurn_paused, 1), is("told", shows(turns), 0), is("root too", turn(floors, 0), 0);
    // argv: "NAME" of every switch the drivers publish with Who::Screen, collected by kernel_switches.sh
    for (int i = 0; i < kTryCount; ++i) {
        bool published = false;
        for (int a = 1; a < argc; ++a) published = published || !strcmp(argv[a], kTrySwitches[i].name);
        is(kTrySwitches[i].name, published, 1);
    }
    puts(bad ? "FAILED" : "kernel switches: all passed");
    return bad != 0;
}

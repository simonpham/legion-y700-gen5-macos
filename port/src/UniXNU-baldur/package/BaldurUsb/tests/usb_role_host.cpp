// SPDX-License-Identifier: BSD-2-Clause-Patent
// RoleChooser (BaldurUsbRole.h) as the port's loop asks it, every 50 ms, with what is really at the other end. Counts how often and for how long the port is a
// device, because each time takes the host away from everything else.
#include "../BaldurUsbRole.h"
#include <stdio.h>
#include <functional>

static int bad;
#define CHECK(what) do { if (!(what)) printf("FAILED line %d: %s\n", __LINE__, #what), ++bad; } while (0)

struct World {                                                  // at one moment
    int fed = 0;
    int device = -1, computer = -1;                             // the connector it is at, -1: none
    bool asleep = false;                                        // the computer does not use the bus
};
struct Port {
    RoleChooser rule;
    uint64_t ms = 1000, deviceMs = 0, foundAt = 0, resetIn = 0, quietFrom = 0;
    bool device = false, seen = false;
    int tries = 0;

    void run(uint32_t forMs, const World &w)
    {
        for (const uint64_t end = ms + forMs; ms < end; ms += 50) {
            if (!device) {
                if (!rule.tryDevice(ms, w.fed, w.device >= 0)) continue;
                device = true, seen = false, resetIn = 0, quietFrom = 0, ++tries;
            }
            deviceMs += 50;
            const int at = int(rule.connector(ms, seen));
            const bool there = w.computer == at && !w.asleep;
            if (there && !seen && (resetIn += 50) >= 900) seen = true, foundAt = ms;            // a Mac takes most of a second
            if (there) quietFrom = 0; else if (!quietFrom) quietFrom = ms;
            if (!rule.stay(ms, w.fed, seen, seen && quietFrom ? uint32_t(ms - quietFrom) : 0)) device = false;
        }
    }
};

int main()
{
    { Port p; p.run(60000, {});                         CHECK(!p.tries); }                      // nothing plugged in
    { Port p; p.run(600000, {1});                       CHECK(p.tries == 1 && p.deviceMs <= 5100 && !p.device); }      // a charger
    { Port p; p.run(600000, {1, 0});                    CHECK(!p.tries); }                      // a monitor or dock that charges
    { Port p; p.run(600000, {-1, -1, 0});               CHECK(!p.tries); }                      // nobody tells about the 5 V
    { Port p; p.run(60000, {1, -1, 0});                 CHECK(p.device && p.foundAt < 6000 && p.tries == 1); }        // a computer at the bottom
    { Port p; p.run(60000, {1, -1, 1});                 CHECK(p.device && p.foundAt < 9000 && p.tries == 1); }        // at the side
    {   // pulled, then a stick; then the computer again
        Port p; p.run(20000, {1, -1, 0}); CHECK(p.device);
        p.run(200, {0}); CHECK(!p.device);
        p.run(60000, {0, 0}); CHECK(!p.device && p.tries == 1);
        p.run(20000, {1, -1, 0}); CHECK(p.device && p.tries == 2);
    }
    {   // pulled and plugged again within one look of the loop: the 5 V never seem to go, the bus does
        Port p; p.run(20000, {1, -1, 0});
        p.run(30000, {1, -1, 0, true}); CHECK(p.device);                                        // a computer that sleeps for a while keeps it
        p.run(10000, {1, -1, 0}); CHECK(p.device && p.tries == 1);
    }
    {   // the computer's cable is pulled while a charger feeds the other connector: a host again after a minute and one more look around
        Port p; p.run(20000, {1, -1, 0});
        p.run(90000, {1}); CHECK(!p.device && p.tries == 2);
        p.run(600000, {1}); CHECK(p.tries == 2);
        p.run(5000, {1, 0}); CHECK(!p.device);                                                  // so a keyboard is seen
    }
    {   // a charger, and a keyboard that comes and goes at the other connector: the port has tried already
        Port p; p.run(20000, {1}); for (int i = 0; i < 5; ++i) p.run(20000, {1, 1}), p.run(20000, {1});
        CHECK(p.tries == 1);
    }
    {   // a hub that takes two seconds to show its first device is not taken for a computer
        Port p; p.run(2000, {1}); p.run(60000, {1, 0}); CHECK(!p.tries);
    }
    {   // told to be a device (1), then to choose (2): the computer keeps it
        Port p; p.rule.begin(p.ms); p.device = true; p.run(30000, {1, -1, 0}); CHECK(p.device && !p.tries);
    }
    printf(bad ? "%d FAILED\n" : "all passed\n", bad);
    return bad != 0;
}

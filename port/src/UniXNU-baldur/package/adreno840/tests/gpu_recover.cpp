// SPDX-License-Identifier: BSD-2-Clause-Patent
// BaldurGpuRecover.h: who may touch the GPU after a restart that did not work, and which restarts are refused.
//   xcrun clang++ -std=c++20 -Wall -Wextra package/adreno840/tests/gpu_recover.cpp -o /tmp/recover && /tmp/recover
#include <cstdio>
#include <cstdlib>
#include "../BaldurGpuRecover.h"

#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)

struct Model {
    int out = 0;                // others: 0 let in, 1 locked out, 2 only the clock thread
    int fails = 0;              // the step that does not work, as bgr_restart numbers them
    bool busy = false;          // the clock thread does not leave the GMU
    int gmu = 0;
};
static int step(void *m, int n) { return static_cast<Model *>(m)->fails == n; }
static int quiesce(void *cookie, int on)
{
    Model &m = *static_cast<Model *>(cookie);
    m.out = on;                 // recoverQuiesce() of IcelandGpuPower.cpp shuts the door first and then waits for whoever is inside
    return on == 1 && m.busy;
}
static bgr_ops ops(Model &m)
{
    return {&m, quiesce, [](void *c) { return step(c, 2); }, [](void *c) { return step(c, 3); }, [](void *c) { return step(c, 4); }, [](void *c) { return step(c, 5); },
            [](void *c, uint32_t) { return step(c, 6); }, [](void *c) { return step(c, 7); }, [](void *c) { return step(c, 8); }, [](void *c) { return step(c, 9); },
            [](void *c) { ++static_cast<Model *>(c)->gmu; return 0; }};
}

int main()
{
    const uint64_t second = 1000000;
    {   // It works: everybody is back.
        Model m;
        bgr_state s = {};
        const bgr_ops o = ops(m);
        s.mode = BGR_RECOVER_WARM;
        CHECK(bgr_restart(&o, &s, 7, second) == 0 && m.out == 0 && s.done == 1 && !s.failed);
    }
    for (int fails = 2; fails <= 9; ++fails) {      // It does not: the clock thread still watches the heat.
        Model m;
        bgr_state s = {};
        const bgr_ops o = ops(m);
        s.mode = BGR_RECOVER_WARM, m.fails = fails;
        CHECK(bgr_restart(&o, &s, 7, second) == unsigned(fails) && m.out == 2 && s.failed == 1 && !s.given_up);
        CHECK(bgr_restart(&o, &s, 7, 9 * second) == unsigned(fails) && s.given_up && !bgr_allowed(&s, &bgr_limits_default, 99 * second));
    }
    {   // Somebody does not leave: the restart does not happen, and nobody stays locked out for it.
        Model m;
        bgr_state s = {};
        const bgr_ops o = ops(m);
        s.mode = BGR_RECOVER_WARM, m.busy = true;
        CHECK(bgr_restart(&o, &s, 7, second) == 1 && s.failed == 1);
        CHECK(m.out == 2);
    }
    {   // The limits. The hang thread looks every 500 ms and may find the next job hung at its first look: five in a minute come at
        // once, then one every ten seconds (m3-log17: six programs in ten seconds, and the desktop stood still until the tablet was restarted).
        Model m;
        bgr_state s = {};
        const bgr_ops o = ops(m);
        s.mode = BGR_RECOVER_WARM;
        uint64_t now = second;
        for (unsigned i = 0; i < 5; ++i, now += second / 2) {
            CHECK(bgr_allowed(&s, &bgr_limits_default, now));
            CHECK(!bgr_restart(&o, &s, i, now));
        }
        CHECK(!bgr_allowed(&s, &bgr_limits_default, now) && s.refused == 1 && !s.given_up);
        for (unsigned i = 5; i < 9; ++i) {
            const uint64_t last = s.last_us;
            CHECK(bgr_waits(&s, &bgr_limits_default, now) && bgr_waits(&s, &bgr_limits_default, last + 10 * second - 1));
            now = last + 10 * second;
            CHECK(!bgr_waits(&s, &bgr_limits_default, now) && bgr_allowed(&s, &bgr_limits_default, now));
            CHECK(!bgr_restart(&o, &s, i, now));
            now += second / 2;
        }
        now = 61 * second;                          // a new minute: at once again
        CHECK(!bgr_waits(&s, &bgr_limits_default, now) && bgr_allowed(&s, &bgr_limits_default, now) && s.refused == 1);
        CHECK(!bgr_restart(&o, &s, 9, now) && !bgr_allowed(&s, &bgr_limits_default, now + second / 10));
        while (s.attempts < 32) {                   // Nobody waits for ever: the boot's limit still ends it, however slow they come.
            now += 60 * second;
            CHECK(bgr_allowed(&s, &bgr_limits_default, now) && !bgr_restart(&o, &s, s.attempts, now));
        }
        now += 60 * second;
        CHECK(!bgr_waits(&s, &bgr_limits_default, now) && !bgr_allowed(&s, &bgr_limits_default, now) && s.given_up);
    }
    {   // Where the command processor stood. The registers as they were at the hang of 2026-12-27 (m3-log14), each one's number from Mesa's a6xx.xml,
        // variants "A8XX-": 0x903 is the first list's whole size, not the second list's address, which the log then gave as 0x0020108000000a06.
        static const struct {uint32_t reg, value;} regs[] = {{0x900, 0x49000}, {0x901, 1}, {0x902, 1926}, {0x903, 0xa06}, {0x904, 0x201080}, {0x905, 1}, {0x906, 0}, {0x907, 77}};
        bgr_io io = {};
        io.gpu_read32 = [](void *, uint32_t reg, uint32_t *out) { *out = 0; for (const auto &r : regs) if (r.reg == reg) *out = r.value; return 0; };
        io.gmu_read32 = [](void *, uint32_t, uint32_t *out) { *out = 0; return 0; };
        bgr_dump d = {};
        bgr_collect(&io, &d, 1);
        CHECK(d.ib1_hi == 1 && d.ib1_lo == 0x49000 && d.ib1_size == 1926 && d.ib1_all == 2566);
        CHECK(d.ib2_hi == 1 && d.ib2_lo == 0x201080 && d.ib2_size == 0 && d.ib2_all == 77);
    }
    std::puts("ok");
}

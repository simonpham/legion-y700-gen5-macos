// SPDX-License-Identifier: BSD-2-Clause-Patent
// BaldurGpuHang.h: which work that does not finish is a hang, looked at every 500 ms.
#include <cstdio>
#include <cstdlib>
#include "../BaldurGpuHang.h"
#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)
constexpr uint32_t Works = 0x00ec2405, Rests = 0x00000005;     // the status at the hang of m3-log14, and a command processor alone

// Looks until the verdict; returns after how many ms of the job it came, 0 for never within 30 s.
template <typename Status, typename Moves> static unsigned judge(Status status, Moves moves, bgh_verdict *verdict, bgh_state *out = nullptr)
{
    bgh_state s = {};
    uint32_t cp[BGH_CP_WORDS] = {1, 2, 3};
    for (unsigned ms = 100; ms < 30000; ms += 500) {
        if (moves(ms)) ++cp[4];
        *verdict = bgh_look(&s, uint64_t(ms) * 1000 + 7000000, 41, cp, status(ms));
        if (out) *out = s;
        if (*verdict) return ms;
    }
    return 0;
}
int main()
{
    bgh_verdict v;
    bgh_state s;
    const auto never = [](unsigned) { return false; };
    CHECK(judge([](unsigned) { return Rests; }, never, &v) == 600 && v == BGH_HUNG_IDLE);                       // stopped: found at the second look
    CHECK(judge([](unsigned) { return Works; }, never, &v, &s) == 10100 && v == BGH_HUNG_WORKING && s.old_rule);    // endless: 10 s, and no longer
    CHECK(judge([](unsigned ms) { return ms < 3000 ? Works : Rests; }, never, &v) == 3600 && v == BGH_HUNG_IDLE);    // worked, then stopped
    CHECK(judge([](unsigned ms) { return ms == 2100 ? Rests : Works; }, never, &v) == 10100);                       // one unlucky look decides nothing
    CHECK(judge([](unsigned) { return Rests; }, [](unsigned ms) { return ms < 1500; }, &v) == 1600 && v == BGH_HUNG_IDLE);  // the CP moved, then stood
    {   // A new job starts from the beginning, and so does one after a rest.
        bgh_state t = {};
        uint32_t cp[BGH_CP_WORDS] = {};
        uint64_t now = 1000000;
        for (uint32_t fence = 1; fence < 60; ++fence, now += 500000) CHECK(bgh_look(&t, now, fence, cp, Rests) == BGH_GO_ON);
        bgh_rest(&t);
        CHECK(bgh_look(&t, now + 60000000, 59, cp, Rests) == BGH_GO_ON);
    }
    std::puts("ok");
}

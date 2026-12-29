// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of HangRestart.h against a secure world that answers as Linux's qcom_scm.c expects it to.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include "HangRestart.h"
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)
using namespace baldur_hang;

struct World {
    uint32_t word = 0x10;                       // as the boot program leaves it
    bool debugStop = true, mayRead = true, mayWrite = true, deaf = false;
    unsigned interruptions = 0, reads = 0, writes = 0, calls = 0;
    int64_t refuse = 0, result = 0;             // the last call: refused, or taken with a result
    uint64_t pending[8] = {}, session = 0;

    void operator()(uint64_t (&x)[8])
    {
        ++calls;
        if (x[0] == 0xc2000501) {
            CHECK(x[1] == 1 && x[2] == 0x1fd9000);
            ++reads;
            if (!mayRead) { x[0] = uint64_t(-4); x[1] = 0xdead; return; }
            x[0] = 0, x[1] = word;
        } else if (x[0] == 0xc2000502) {
            CHECK(x[1] == 2 && x[2] == 0x1fd9000);
            ++writes;
            if (!mayWrite) { x[0] = uint64_t(-4); return; }
            if (!deaf) word = uint32_t(x[3]);
            x[0] = 0;
        } else {
            if (x[0] == 0x42000109) {
                CHECK(!session && !x[6]);
                std::memcpy(pending, x, sizeof pending);
            } else CHECK(x[0] == 1 && session && x[6] == session && !std::memcmp(pending + 1, x + 1, 5 * sizeof x[0]) && !x[7]);     // the same call, continued
            CHECK(x[1] == 2 && x[2] == 1 && x[3] == 0);
            if (interruptions) {
                --interruptions;
                session = 0x5e55 + interruptions;
                x[0] = 1, x[1] = 0x1111, x[2] = 0x2222, x[3] = 0x3333, x[6] = session;          // what came back is not what to send again
                return;
            }
            session = 0;
            x[0] = uint64_t(refuse), x[1] = uint64_t(result);
            if (!refuse && !result) debugStop = false;
        }
    }
};

int main()
{
    { World w; const Report r = arrange(w, 0); CHECK(r.after == After::NotAsked && !w.calls); }
    { World w; const Report r = arrange(w, 1); CHECK(r.after == After::Dump && r.before == 0x10 && w.calls == 1 && w.word == 0x10 && w.debugStop); }
    for (uint32_t bits : {0x10u, 0x20u, 0x30u}) {                                               // the whole memory, a small dump, both; the rest of the word stays
        World w; w.word = 0x80000a05u | bits;
        const Report r = arrange(w, 2);
        CHECK(r.after == After::Restart && r.before == (0x80000a05u | bits) && r.now == 0x80000a05u && w.word == 0x80000a05u && r.changed && !w.debugStop && !r.debugStop);
    }
    { World w; w.word = 0; const Report r = arrange(w, 2); CHECK(r.after == After::Restart && !w.writes && !r.changed && !w.debugStop); }
    { World w; w.mayRead = false; const Report r = arrange(w, 2); CHECK(r.after == After::Unknown && r.read == -4 && !r.before && !w.writes && w.calls == 1); }
    { World w; w.mayWrite = false; const Report r = arrange(w, 2); CHECK(r.after == After::Dump && r.write == -4 && w.word == 0x10); }
    { World w; w.deaf = true; const Report r = arrange(w, 2); CHECK(r.after == After::Dump && !r.write && r.now == 0x10); }                 // said yes, did not
    { World w; w.interruptions = 7; const Report r = arrange(w, 2); CHECK(r.after == After::Restart && !w.debugStop && !r.debugStop); }
    { World w; w.interruptions = 1u << 20; const Report r = arrange(w, 2); CHECK(r.debugStop == 1 && w.calls < 10010 && r.after == After::Restart); }
    { World w; w.refuse = -1; const Report r = arrange(w, 2); CHECK(r.debugStop == -1 && r.after == After::Restart && w.debugStop); }
    { World w; w.result = -22; const Report r = arrange(w, 2); CHECK(r.debugStop == -22 && w.debugStop); }
    std::puts("ok");
}

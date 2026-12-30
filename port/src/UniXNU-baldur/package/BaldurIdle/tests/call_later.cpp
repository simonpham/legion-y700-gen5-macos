// SPDX-License-Identifier: BSD-2-Clause-Patent
// CallLater.h: single steps, then random runs on eight pretended cores, then real threads. No call may be lost, none may come late, and the kernel's own timer
// must ring as if nothing shared it.
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <thread>
#include <vector>

#include "CallLater.h"

using namespace baldur_idle;

static int bad = 0;
#define CHECK(what) do { if (!(what)) printf("WRONG line %d: %s\n", __LINE__, #what), ++bad; } while (0)

constexpr unsigned kCores = 8;
constexpr uint64_t kWait = 1229;        // 64 us at 19.2 MHz

struct World {
    uint64_t time = 1000, at[kCores];
    unsigned core = 0, sent[kCores] = {};
    std::vector<unsigned> calls;
    World() { for (uint64_t &a : at) a = 1u << 30; }
    uint64_t now() { return time; }
    uint64_t timer() { return at[core]; }
    void setTimer(uint64_t t) { at[core] = t; }
    void call(unsigned from, unsigned to) { CHECK(from == core); ++sent[to]; calls.push_back(to); }
};
typedef CallLater<World, kCores> Later;

static void steps()
{
    {   // sent by the timer, after the wait and not before, and the kernel does not hear of it
        World w; Later l;
        l.keep(w, 0, 3, kWait);
        CHECK(w.calls.empty() && w.at[0] == 1000 + kWait);
        w.time += kWait;
        CHECK(l.ring(w, 0) && w.sent[3] == 1 && w.at[0] == 1u << 30);
        CHECK(!l.ring(w, 0));                                       // nothing left: the next ring is the kernel's
    }
    {   // taken back by the core that kept it: no call, no ring for it
        World w; Later l;
        l.keep(w, 0, 3, kWait), l.takeBack(w, 0, 3);
        CHECK(w.at[0] == 1u << 30);
        l.idle(w, 0);
        CHECK(w.calls.empty() && l.counts().taken == 1);
    }
    {   // taken back by another core: one ring for nobody
        World w; Later l;
        l.keep(w, 0, 3, kWait);
        w.core = 5, l.takeBack(w, 5, 3), w.core = 0;
        w.time += kWait;
        CHECK(l.ring(w, 0) && w.calls.empty() && w.at[0] == 1u << 30);
    }
    {   // the kernel sets a later timer meanwhile (it does so at every switch of threads): the call is still on time
        World w; Later l;
        l.keep(w, 0, 3, kWait), w.time += 100, l.timer(w, 0, w.time + 190000);
        CHECK(w.at[0] == 1000 + kWait);
        w.time = 1000 + kWait;
        CHECK(l.ring(w, 0) && w.sent[3] == 1 && w.at[0] == 1100 + 190000);
    }
    {   // the kernel sets an earlier one: it hears its own ring, sets the next, and the call is still on time
        World w; Later l;
        l.keep(w, 0, 3, kWait), l.timer(w, 0, 1500);
        CHECK(w.at[0] == 1500);
        w.time = 1500;
        CHECK(!l.ring(w, 0) && w.calls.empty());
        l.timer(w, 0, 900000);
        CHECK(w.at[0] == 1000 + kWait);
    }
    {   // both at once: the call goes out and the kernel hears it too
        World w; Later l;
        l.keep(w, 0, 3, kWait), l.timer(w, 0, 1000 + kWait);
        w.time = 1000 + kWait;
        CHECK(!l.ring(w, 0) && w.sent[3] == 1);
    }
    {   // the core stands still for a sleep: out at once, and the timer, which is the sleep's now, stays as it is
        World w; Later l;
        l.keep(w, 0, 3, kWait), w.at[0] = 77777, l.stand(w, 0), l.stand(w, 0);
        CHECK(w.sent[3] == 1 && w.at[0] == 77777);
        l.timer(w, 0, 5000);
        CHECK(w.at[0] == 5000);
    }
    {   // idle: out at once, and the timer is the kernel's again, so that this core does not wake for the call
        World w; Later l;
        l.keep(w, 0, 3, kWait), l.keep(w, 0, 4, kWait), l.idle(w, 0);
        CHECK(w.sent[3] == 1 && w.sent[4] == 1 && w.at[0] == 1u << 30 && l.counts().idle == 2);
    }
}

// Random events. Beside it a plain record of what is owed: (from, to) and until when.
static void runs(unsigned seed)
{
    std::mt19937 random(seed);
    World w; Later l;
    uint64_t owed[kCores][kCores] = {}, kernel[kCores], heard[kCores] = {};      // owed: latest moment; 0 nothing
    for (uint64_t &k : kernel) k = 1u << 30;
    for (unsigned step = 0; step < 4000; ++step) {
        w.time += random() % 400;
        for (unsigned c = 0; c < kCores; ++c) {                     // timers that are due ring before anything else happens on that core
            while (w.at[c] <= w.time) {
                w.core = c;
                const uint64_t rang = w.at[c], now = w.time;
                w.time = rang > now ? rang : now;
                w.calls.clear();
                const bool ours = l.ring(w, c);
                for (unsigned to : w.calls) { CHECK(owed[c][to]); owed[c][to] = 0; }
                CHECK(!ours || kernel[c] > w.time);                 // the kernel's own ring is never swallowed
                if (!ours) heard[c] = w.time, kernel[c] = w.time + 1 + random() % 20000, l.timer(w, c, kernel[c]);
            }
            for (unsigned to = 0; to < kCores; ++to) CHECK(!owed[c][to] || w.time <= owed[c][to] + 400);      // nothing overdue is still waiting
        }
        const unsigned c = random() % kCores, to = (c + 1 + random() % (kCores - 1)) % kCores;
        w.core = c, w.calls.clear();
        switch (random() % 5) {
        case 0: case 1:
            l.keep(w, c, to, kWait);
            if (!owed[c][to]) owed[c][to] = w.time + kWait;
            CHECK(w.calls.empty());
            break;
        case 2:
            kernel[c] = w.time + random() % 30000, l.timer(w, c, kernel[c]);
            CHECK(w.at[c] <= kernel[c]);
            break;
        case 3:
            l.idle(w, c);
            for (unsigned t : w.calls) { CHECK(owed[c][t]); owed[c][t] = 0; }
            for (unsigned t = 0; t < kCores; ++t) CHECK(!owed[c][t]);
            CHECK(w.at[c] == kernel[c]);                            // asleep only the kernel's timer wakes it
            break;
        default:
            l.takeBack(w, c, to);
            for (unsigned n = 0; n < kCores; ++n) owed[n][to] = 0;
            CHECK(w.calls.empty());
        }
    }
    const CallsKept n = l.counts();
    CHECK(n.kept > 1000 && n.taken && n.rang && n.idle);
}

// Eight threads, each a core. Every call that was kept is either sent or taken back, once: the sum tells.
struct Real {
    std::atomic<uint64_t> *sent;
    uint64_t *at;
    uint64_t *time;
    uint64_t now() { return *time; }
    uint64_t timer() { return *at; }
    void setTimer(uint64_t t) { *at = t; }
    void call(unsigned, unsigned) { sent->fetch_add(1, std::memory_order_relaxed); }
};
static void threads()
{
    static CallLater<Real, kCores> l;
    std::atomic<uint64_t> sent{0}, asked{0};
    std::vector<std::thread> all;
    for (unsigned c = 0; c < kCores; ++c) all.emplace_back([&, c] {
        uint64_t at = ~0ull, time = 0, mine = 0;
        Real board = {&sent, &at, &time};
        std::mt19937 random(c + 1);
        for (unsigned i = 0; i < 60000; ++i) {
            time += random() % 500;
            if (at <= time && !l.ring(board, c)) l.timer(board, c, time + 5000);
            const unsigned to = (c + 1 + random() % (kCores - 1)) % kCores;
            if (random() % 3) l.takeBack(board, c, to);
            else l.keep(board, c, to, kWait), ++mine;
            if (random() % 16 == 0) l.idle(board, c);
        }
        l.idle(board, c);
        asked.fetch_add(mine);
    });
    for (std::thread &t : all) t.join();
    const CallsKept n = l.counts();
    CHECK(n.kept == asked && n.rang + n.idle == sent && n.taken + sent <= asked && n.taken && sent);   // two for one core out of one is one call
}

int main()
{
    steps();
    for (unsigned seed = 1; seed <= 400 && !bad; ++seed) runs(seed);
    threads();
    puts(bad ? "call_later: WRONG" : "a kept call is sent once and on time, or taken back; the kernel's timer rings as before");
    return bad != 0;
}

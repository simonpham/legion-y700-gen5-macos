// SPDX-License-Identifier: BSD-2-Clause-Patent
// JobOrder.h on a GPU made of a clock: programs that always have the next job ready, a desktop that hands in a small one every 8.3 ms.
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <functional>
#include <random>
#include <vector>
#include "../JobOrder.h"
using baldur_job_order::Order;
#define CHECK(what) do { if (!(what)) { printf("job_order.cpp:%d: %s\n", __LINE__, #what); exit(1); } } while (0)

static bool gAlike;                                                            // the rule about commands of the same length; here they are as long as the job takes
struct Result { double done, busy, wait_mean, wait_most; unsigned held; };      // jobs a second, share of the time the GPU worked, the desktop's waits in ms
// Each program's jobs take what its function says (us). wake: from the end of a job, or from a waiter's time being up, until the waiter runs (us).
static Result play(const std::vector<std::function<uint32_t(std::mt19937 &)>> &programs, bool ordered, unsigned most_ahead = 32, uint64_t wake = 60, bool desktop = true)
{
    static Order order; order = Order{}; order.alike = gAlike;
    struct InLine { uint32_t fence; int pid; uint64_t given; uint32_t takes; };
    std::mt19937 dice(7);
    std::deque<InLine> line;
    std::deque<unsigned> waiting;                                               // programs, in the order they came
    std::vector<unsigned> ahead(programs.size(), 0);
    std::vector<bool> waits(programs.size(), false);
    std::vector<uint64_t> since(programs.size(), 0);                            // when its waiting job came
    std::vector<double> desk;
    uint32_t fence = 0; uint64_t now = 0, began = 0, busy = 0, jobs = 0, next_desk = 5000, look = 0; Result r{};
    const uint64_t end = 20000000;
    const auto give = [&](int pid, uint32_t takes) {
        if (line.empty()) began = now;
        line.push_back({++fence, pid, now, takes}); order.given(fence, pid, takes, now);
    };
    while (now < end) {
        for (unsigned p = 0; p < programs.size(); ++p) if (!waits[p] && ahead[p] < most_ahead) { waits[p] = true; since[p] = now; waiting.push_back(p); if (!ordered || waiting.size() == 1) look = std::min(look, now); }
        while (!waiting.empty() && look <= now) {
            const uint32_t hold = ordered ? order.hold(int(waiting.front()) + 100, now) : 0;
            if (hold) { look = now + hold + wake; ++r.held; break; }
            const unsigned p = waiting.front(); waiting.pop_front(); waits[p] = false; ++ahead[p];
            if (now > since[p]) order.held(int(p) + 100, now - since[p]);
            give(int(p) + 100, programs[p](dice));
            if (ordered) look = now + 5;                                        // the next one in the line of waiters is woken and looks
            for (unsigned q = 0; q < programs.size(); ++q) if (!waits[q] && ahead[q] < most_ahead) { waits[q] = true; since[q] = now; waiting.push_back(q); }
        }
        uint64_t next = end;
        if (!line.empty()) next = std::min(next, began + line.front().takes);
        if (desktop) next = std::min(next, next_desk);
        if (!waiting.empty()) next = std::min(next, look);
        now = std::max(next, now + 1);
        if (!line.empty() && now >= began + line.front().takes) {
            const InLine job = line.front(); line.pop_front();
            busy += job.takes; began = now;
            order.took(job.pid, job.takes, job.takes, now); order.finished(job.fence, now);
            if (job.pid == 1) desk.push_back((now - job.given) / 1e3); else { ++jobs; --ahead[job.pid - 100]; }
            look = std::min(look, now + wake);
        }
        if (desktop && now >= next_desk) { give(1, 300); next_desk += 8333; }
    }
    for (double w : desk) r.wait_mean += w / desk.size(), r.wait_most = std::max(r.wait_most, w);
    r.done = jobs / (end / 1e6); r.busy = double(busy) / end;
    return r;
}
// A game with one thread: it calculates for cpu us, then hands in its picture's jobs itself and stands there while one is held, and has at most three
// pictures under way. handed_over: another thread hands them in, and the game's own goes on. Time goes by in steps of 10 us.
struct Game { double pictures, stood, desk_mean, desk_most; };                  // pictures a second, ms a picture the thread stood, the desktop's waits in ms
static Game game(uint32_t cpu, const std::vector<uint32_t> &parts, bool ordered, bool handed_over = false, uint32_t period = 0)
{
    static Order order; order = Order{}; order.alike = gAlike;
    struct InLine { uint32_t fence; int pid; uint64_t given; uint32_t takes; bool last; };
    std::deque<InLine> line; std::deque<std::pair<uint32_t, bool>> to_hand_in;
    uint32_t fence = 0; uint64_t began = 0, look = 0, came = 0, ready = cpu, next_desk = 5000, picture = 0; unsigned under_way = 0, pictures = 0; size_t part = 0; bool asks = false;
    double stood = 0, sum = 0, most = 0; unsigned desk = 0; const uint64_t end = 20000000;
    const auto give = [&](uint64_t now, int pid, uint32_t takes, bool last) { if (line.empty()) began = now; line.push_back({++fence, pid, now, takes, last}); order.given(fence, pid, takes, now); };
    for (uint64_t now = 0; now < end; now += 10) {
        while (!line.empty() && now >= began + line.front().takes) {
            const InLine job = line.front(); line.pop_front(); began += job.takes; order.took(job.pid, job.takes, job.takes, now); order.finished(job.fence, now); look = std::min(look, now + 60);
            if (job.pid == 1) { const double w = (now - job.given) / 1e3; sum += w; most = std::max(most, w); ++desk; } else if (job.last) --under_way;
        }
        if (now >= next_desk) { give(now, 1, 300, false); next_desk += 8333; }
        if (now >= ready && (handed_over || to_hand_in.empty()) && part == 0 && (under_way >= 3 || now < picture)) {}             // three pictures under way, or the panel's turn is not yet
        else if (now >= ready && part < parts.size() && (handed_over || to_hand_in.empty())) {
            if (!part) ++under_way, picture = now + period;
            do to_hand_in.push_back({parts[part], part + 1 == parts.size()}); while (++part < parts.size() && handed_over);
        }
        while (!to_hand_in.empty()) {
            if (!asks) asks = true, came = look = now;
            if (now < look) break;
            const uint32_t hold = ordered ? order.hold(100, now) : 0;
            if (hold) { look = now + hold + 60; break; }
            if (now > came) { order.held(100, now - came); if (!handed_over) stood += (now - came) / 1e3; }
            give(now, 100, to_hand_in.front().first, to_hand_in.front().second); to_hand_in.pop_front(); asks = false;
            if (!handed_over && part < parts.size()) { to_hand_in.push_back({parts[part], part + 1 == parts.size()}); ++part; }
        }
        if (now >= ready && part == parts.size() && (handed_over || to_hand_in.empty())) { ++pictures; part = 0; ready = now + cpu; }
    }
    return {pictures / (end / 1e6), stood / pictures, sum / desk, most};
}
// A real game (BACKLOG 157), by its timeline on the tablet: one thread calculates 12 ms and gives its 16 jobs to a queue; the other one takes the finished
// picture, hands in two jobs, waits until they are in the line, calculates, hands in two more and waits again. One picture may lie between, and three may be
// under way. Without the order the tablet drew 82 of them a second, with rule 1 it drew 64. scale: how long its jobs take, in percent of those at 902 MHz.
struct Flutter { double pictures, stood, desk_mean, desk_most; };
static Flutter flutter(bool ordered, uint32_t scale)
{
    static Order order; order = Order{}; order.alike = gAlike;
    struct InLine { uint32_t fence; int pid; uint64_t given; uint32_t takes; bool last; };
    struct Asks { uint32_t takes; bool second, last; uint64_t came; };
    static const uint32_t scene[] = {3850, 170, 2080, 25, 25, 30, 15, 15, 15, 12, 35, 10, 12, 15, 310, 70};
    std::deque<InLine> line; std::deque<Asks> asks;
    uint32_t fence = 0; uint64_t began = 0, look = 0, first_ready = 12000, second_ready = 0, stands_from = 0, next_desk = 5000; const uint64_t end = 20000000;
    unsigned drawn = 0, taken = 0, pictures = 0, second_waits = 0, under_way = 0; int step = 0; double stood = 0, sum = 0, most = 0; unsigned desk = 0;
    const auto give = [&](uint64_t now, int pid, uint32_t takes, bool last) { if (line.empty()) began = now; line.push_back({++fence, pid, now, takes, last}); order.given(fence, pid, takes, now); };
    for (uint64_t now = 0; now < end; now += 10) {
        while (!line.empty() && now >= began + line.front().takes) {
            const InLine job = line.front(); line.pop_front(); began += job.takes; order.took(job.pid, job.takes, job.takes, now); order.finished(job.fence, now); look = std::min(look, now + 60);
            if (job.pid == 1) { const double w = (now - job.given) / 1e3; sum += w; most = std::max(most, w); ++desk; } else if (job.last) --under_way;
        }
        if (now >= next_desk) { give(now, 1, 300, false); next_desk += 8333; }
        if (first_ready && now >= first_ready && drawn - taken < 2) { for (uint32_t us : scene) asks.push_back({us, false, false, now}); ++drawn; first_ready = now + 12000; }
        if (!second_waits && step == 0 && taken < drawn && under_way < 3 && now >= second_ready) { ++taken; ++under_way; asks.push_back({1400, true, false, now}); asks.push_back({15, true, false, now}); second_waits = 2; stands_from = now; step = 1; }
        else if (!second_waits && step == 2 && now >= second_ready) { asks.push_back({1150, true, false, now}); asks.push_back({15, true, true, now}); second_waits = 2; stands_from = now; step = 3; }
        while (!asks.empty() && now >= look) {
            const uint32_t hold = ordered ? order.hold(100, now) : 0;
            if (hold) { look = now + hold + 60; break; }
            const Asks job = asks.front(); asks.pop_front();
            if (now > job.came) order.held(100, now - job.came);
            give(now, 100, job.takes * scale / 100, job.last);
            if (job.second && !--second_waits) {
                stood += (now - stands_from) / 1e3;
                if (step == 1) step = 2, second_ready = now + 9000; else step = 0, second_ready = now + 500, ++pictures;
            }
        }
    }
    return {pictures / (end / 1e6), stood / pictures, sum / desk, most};
}
static void tell(const char *what, const Result &a, const Result &b)
{
    printf("%-46s the desktop waits %6.1f ms (%6.1f at most), with the order %4.1f (%4.1f); busy %5.1f %% and %5.1f %%\n", what, a.wait_mean, a.wait_most, b.wait_mean, b.wait_most, a.busy * 100, b.busy * 100);
}

int main()
{
    using D = std::mt19937;
    const auto same = [](uint32_t us) { return [us](D &d) { return us + uint32_t(d() % (us / 20 + 1)); }; };
    for (const bool alike : {false, true}) {
    gAlike = alike; printf("--- rule %u\n", 1 + alike);
    {   // The case of the issue: 32 jobs of 4 ms in front of the desktop. Less than 8 ms, and the program loses next to nothing.
        const Result a = play({same(4000)}, false), b = play({same(4000)}, true);
        tell("jobs of 4 ms, 32 of them handed in", a, b);
        CHECK(a.wait_most > 100); CHECK(b.wait_most < 8); CHECK(b.wait_mean < 4); CHECK(b.done > a.done * 0.99);
    }
    {   // Small jobs must not cost a trip to the program each: many are in the line at once.
        const Result a = play({same(100)}, false), b = play({same(100)}, true);
        tell("jobs of 0.1 ms", a, b);
        CHECK(b.wait_most < 3); CHECK(b.done > a.done * 0.98);
    }
    {   // A game's picture is made of jobs of all sizes.
        unsigned n = 0; const auto game = [&n](D &) { static const uint32_t us[] = {200, 300, 7000, 1500, 150, 2500}; return us[n++ % 6]; };
        const Result a = play({game}, false, 18), b = play({game}, true, 18);
        tell("a game, 11.6 ms a picture, three of them ahead", a, b);
        CHECK(a.wait_mean > 25); CHECK(b.wait_most < 16); CHECK(b.wait_mean < 9); CHECK(b.done > a.done * 0.97);
    }
    {   // Two programs share the GPU by turns, whoever hands in more.
        const Result b = play({same(4000), same(4000)}, true);
        tell("two programs with jobs of 4 ms", play({same(4000), same(4000)}, false), b);
        CHECK(b.wait_most < 8); CHECK(b.busy > 0.99);
    }
    {   // One job of 5 s among small ones: nothing helps while it runs, and nothing breaks.
        unsigned n = 0; const auto odd = [&n](D &) { return ++n == 400 ? 5000000u : 1000u; };
        const Result a = play({odd}, false); n = 0; const Result b = play({odd}, true);
        tell("one job of 5 s", a, b);
        CHECK(b.wait_most > 1000 && b.wait_most < 5010); CHECK(b.busy > 0.98);
    }
    {   // Nobody else there: the same speed.
        const Result a = play({same(16000)}, false, 3, 60, false), b = play({same(16000)}, true, 3, 60, false);
        CHECK(b.done > a.done * 0.995);
    }
    }
    gAlike = false;
    // A real one. With every small job taken for the big one its second thread stands for 2.5 ms of every picture here, and on the tablet, where no picture is
    // like the last, for up to 18. Rule 2 takes a fifth of that where its threads set the pace; where the GPU does, all three draw the same and only the desktop
    // sees the difference.
    for (const uint32_t scale : {100u, 200u}) {
        const Flutter a = flutter(false, scale), b = flutter(true, scale); gAlike = true; const Flutter c = flutter(true, scale); gAlike = false;
        const struct { const char *name; const Flutter &f; } all[] = {{"no order", a}, {"rule 1", b}, {"rule 2", c}};
        for (const auto &e : all) printf("a real game, its jobs at %3u %%, %-9s %5.1f pictures a second, %5.2f ms of each stood, the desktop waits %4.1f ms (%4.1f)\n", scale, e.name,
                                         e.f.pictures, e.f.stood, e.f.desk_mean, e.f.desk_most);
        CHECK(c.pictures > a.pictures * 0.985); CHECK(c.desk_most < 13);
        if (scale == 100) { CHECK(b.stood > 2); CHECK(c.stood < 1); } else { CHECK(a.desk_mean > 20); CHECK(c.desk_mean < 5); }
    }
    {   // Games whose drawing thread hands in its jobs itself (OpenGL always does; tools/ahead/gameloop and glloop measure it on the tablet).
        const struct { const char *name; uint32_t cpu; std::vector<uint32_t> parts; } games[] = {{"8 ms processor, 5 x 1.6 ms graphics", 8000, {1600, 1600, 1600, 1600, 1600}},
            {"8 ms processor, 1 x 8 ms graphics", 8000, {8000}}, {"4 ms processor, 10 x 1.2 ms graphics", 4000, std::vector<uint32_t>(10, 1200)},
            {"12 ms processor, 3 x 1 ms graphics", 12000, {1000, 1000, 1000}}, {"8 ms processor, 0.2 0.3 5 0.5 2 ms graphics", 8000, {200, 300, 5000, 500, 2000}}};
        for (const bool alike : {false, true}) for (const auto &g : games) {
            gAlike = alike;
            const Game a = game(g.cpu, g.parts, false), b = game(g.cpu, g.parts, true), c = game(g.cpu, g.parts, true, true);
            printf("%-46s %5.1f pictures a second; with the order %5.1f, %4.2f ms of each stood, the desktop waits %3.1f ms (%4.1f); handed over %5.1f, %3.1f ms (%4.1f)\n", g.name, a.pictures,
                   b.pictures, b.stood, b.desk_mean, b.desk_most, c.pictures, c.desk_mean, c.desk_most);
            CHECK(b.pictures > a.pictures * 0.96); CHECK(c.pictures > a.pictures * 0.99); CHECK(b.desk_most < 10);
        }
    }
    {   // The parts: a program nobody knows, a full list, fences that begin again at 0, a waiter that must look again although nothing ends.
        Order o{}; CHECK(!o.hold(7, 0));
        o.given(0xfffffffe, 7, 0, 10); CHECK(o.hold(7, 10) == 1001); o.given(0xffffffff, 7, 0, 10); CHECK(o.hold(7, 10) == Order::LookUs); o.given(0, 7, 0, 10); CHECK(o.count == 3);
        o.finished(0xffffffff, 20); CHECK(o.count == 1); o.finished(0, 30); CHECK(!o.count && !o.hold(7, 30));
        for (int i = 0; i < 20; ++i) o.took(7, 0, 4000, 40);
        o.given(1, 7, 0, 100); CHECK(o.hold(7, 100) == 3001); CHECK(o.hold(7, 3100) == 1); CHECK(!o.hold(7, 3101)); CHECK(!o.hold(7, 900000));
        o.given(2, 7, 0, 3101); CHECK(o.hold(7, 3101) == Order::LookUs); CHECK(o.hold(7, 900000) == Order::LookUs);
        for (unsigned i = 3; i < 400; ++i) o.given(i, 7, 0, 5000);
        CHECK(o.count == Order::Jobs && o.hold(7, 5000) == Order::LookUs); o.finished(399, 6000); CHECK(!o.count);
        o = Order{}; o.took(7, 0, 1000, 10); o.given(1, 7, 0, 100); o.held(7, 3000); o.given(2, 7, 0, 1000); CHECK(!o.programs[0].more);   // held, but the line never stood empty
        o.finished(2, 2000); o.given(3, 7, 0, 2500); CHECK(o.programs[0].more == 500);                                              // empty for 0.5 ms: so much more
        o.programs[0].times[0] = 1000; CHECK(o.hold(7, 2500) == 0); CHECK(o.hold(8, 2500) == 1);                                 // for this one, not for another
        o.finished(3, 3000); o.given(4, 7, 0, 9000); CHECK(o.programs[0].more == 494);                                              // empty, but nobody had held it: 6 ms later 6 us less
        for (int i = 0; i < 9; ++i) { const uint32_t f = 5 + i; o.finished(f - 1, 10000 * f); o.held(7, 90000); o.given(f, 7, 0, 10000 * f + 6000); }
        CHECK(o.programs[0].more == Order::MostLeadUs - Order::LeadUs);                                                          // no more than this
        o.finished(13, 200000); o.held(7, 5000); const uint32_t had = o.programs[0].more; o.given(14, 7, 0, 300000); CHECK(o.programs[0].more < had);  // a pause is no loss
        o.finished(14, 300100); o.given(15, 7, 0, 9000000); CHECK(!o.programs[0].more);                                             // after 7 s it has its old lead
        o = Order{};
        for (int pid = 1; pid < 100; ++pid) o.took(pid, 0, 100, 7000 + pid);       // more programs than places
        o.given(400, 99, 0, 8000); CHECK(o.jobs[o.first].high == 100); o.given(401, 7, 0, 8000); CHECK(o.jobs[(o.first + 1) % Order::Jobs].high == Order::UnknownUs);
    }
    {   // Which of a program's last jobs count.
        Order o{}; o.alike = true;
        const auto expect = [&o](uint32_t bytes, uint32_t low, uint32_t high) {
            o.given(1, 7, bytes, 0); const bool right = o.jobs[o.first].low == low && o.jobs[o.first].high == high; o.finished(1, 0); return right; };
        CHECK(expect(1000, Order::UnknownUs, Order::UnknownUs));                                   // a program that is new here
        for (int i = 0; i < 20; ++i) { o.took(7, 8000, 11000 + i, 1); o.took(7, 160, 60 + i, 1); }
        CHECK(expect(8000, 11012, 11019)); CHECK(expect(7200, 11012, 11019)); CHECK(expect(160, 72, 79));    // those like it, the last eight of them
        CHECK(expect(3000, 76, 11019));                                                            // none like it: the last eight of all
        o.alike = false; CHECK(expect(160, 76, 11019));                                            // rule 1
        o.alike = true; for (int i = 0; i < 48; ++i) o.took(7, 160, 100, 1);
        CHECK(expect(8000, 100, 100));                                                             // too long ago
    }
    printf("job_order: all right\n");
}

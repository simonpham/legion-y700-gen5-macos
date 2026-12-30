// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test: c++ -std=c++17 -Wall -Wextra -fsanitize=address,undefined -I.. picture_chase.cpp -o /tmp/picture_chase && /tmp/picture_chase
#include <cstdio>
#include <cstdlib>
#include "../PictureChase.h"
using namespace baldur_load;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

// A program that makes pictures: WORK ms of a chain of threads at the top clock, REST ms that no clock of the processors changes; at most HZ a second.
struct World {
    double work, rest, hz;
    bool steps = false;                                         // it waits for the panel's beat: 120, 60, 40 a second and nothing between
    double noise = 0;                                           // that part of a picture's time, up or down
    Chase chase{};
    double t = 0, picture = 0;
    uint32_t count = 0, seed = 1;
    uint64_t shown = 0;
    double ms[kChaseTop + 1] = {};                              // spent at each step
    uint32_t busy = 600, panel = 120;
    bool allowed = true, still = false;

    double clock() const { const uint32_t p = kChase[chase.step()].percent; return (p < 30 ? 30 : p) / 100.0; }     // 30: LoadPolicy's floor
    double length()
    {
        seed = seed * 1103515245 + 12345;
        double l = (work / clock() + rest) * (1 + noise * (int((seed >> 16) % 2001) - 1000) / 1000.0);
        const double beat = 1000 / hz;
        if (l < beat) l = beat;
        if (steps) { double n = 1; while (n * beat < l - 1e-9) ++n; l = n * beat; }
        return l;
    }
    void run(double seconds)
    {
        for (const double end = t + seconds * 1000; t < end; t += 20) {
            while (!still && picture + length() <= t) picture += length(), ++count, shown = uint64_t(picture * 1000);
            if (still) picture = t;
            ms[chase.step()] += 20;
            chase.next({uint64_t(t) + 100000, count, shown, panel, busy, allowed});
        }
    }
    double share(uint32_t step) const { double all = 0; for (double m : ms) all += m; return ms[step] / all; }
    void forget() { for (double &m : ms) m = 0; }
    double rate(double seconds) { const uint32_t c = count; run(seconds); return (count - c) / seconds; }
};

int main()
{
    {   // a game whose threads take turns: 50 a second at the floor, 90 at the top. It ends up near the top within three seconds and stays there
        World w{4, 7, 120};
        CHECK(w.rate(0.5) < 52);
        w.run(3);
        CHECK(w.chase.step() >= 4 && w.chase.helped() == 1);
        CHECK(w.rate(60) > 80);
        CHECK(w.share(0) < 0.05);
    }
    {   // a film: 60 a second at any clock. In ten minutes less than two seconds in a hundred at the top, and never for more than a second
        World w{0.5, 1, 60};
        w.run(600);
        CHECK(w.chase.step() == 0 && w.chase.helped() == 0 && w.share(kChaseTop) < 0.02 && w.share(0) > 0.98);
        CHECK(w.chase.tries() <= 17);
    }
    {   // the graphics chip alone is the limit: the same
        World w{0.4, 20, 120};
        w.run(600);
        CHECK(w.share(0) > 0.97);
    }
    {   // it reaches the panel's rate at a middle step: that one, not the top, and not one that loses pictures
        World w{4, 1, 120};
        w.run(10);
        CHECK(w.chase.step() == 2 && w.rate(60) > 115 && w.share(kChaseTop) < 0.1);
    }
    {   // the everyday clock is enough already: nothing is tried
        World w{1, 2, 120};
        w.run(60);
        CHECK(w.chase.tries() == 0 && w.share(0) == 1);
    }
    {   // it waits for the panel's beat: one step more would show nothing (60 stays 60), the top does (120)
        World w{3.7, 3, 120, true};
        CHECK(w.rate(0.6) < 65);
        w.run(5);
        CHECK(w.rate(60) > 112);
    }
    {   // uneven pictures, a fifth up and down: still found, and a film's little unevenness is not taken for a gain
        World w{4, 7, 120, false, 0.2};
        w.run(10);
        CHECK(w.rate(60) > 78);
        World film{0.5, 1, 60, false, 0.02};
        film.run(600);
        CHECK(film.share(0) > 0.97);
    }
    {   // pictures end: down within 300 ms. They go on two seconds later: where they were, at once. After a long pause: from the beginning
        World w{4, 7, 120};
        w.run(6);
        const uint32_t before = w.chase.step();
        CHECK(before >= 4);
        w.still = true;
        w.run(0.3);
        CHECK(w.chase.step() == 0);
        w.run(2);
        w.still = false;
        w.run(0.1);
        CHECK(w.chase.step() == before);
        w.still = true;
        w.run(20);
        w.still = false;
        w.run(0.1);
        CHECK(w.chase.step() == 0);
    }
    {   // a blinking cursor, twice a second, is no picture that keeps coming
        World w{0.1, 500, 120};
        w.run(60);
        CHECK(w.chase.tries() == 0 && w.share(0) == 1);
    }
    {   // hardly any work: no clock can help
        World w{0.1, 14, 120};
        w.busy = 100;
        w.run(60);
        CHECK(w.chase.tries() == 0);
    }
    {   // the panel goes dark or Low Power Mode comes in the middle of a try: down with the next look, and nothing until it is over
        World w{4, 7, 120};
        while (w.chase.step() != kChaseTop) w.run(0.02);
        w.allowed = false;
        w.run(0.02);
        CHECK(w.chase.step() == 0);
        w.forget();
        w.run(30);
        CHECK(w.share(0) == 1);
        w.allowed = true;
        w.run(4);
        CHECK(w.chase.step() >= 4);
    }
    {   // a scene that needs less: it comes down by itself; one that needs more after a long quiet time: found within five seconds
        World w{4, 7, 120};
        w.run(10);
        w.work = 1, w.rest = 2;
        w.run(60);
        CHECK(w.chase.step() == 0);
        w.run(600);
        w.work = 4, w.rest = 7;
        w.run(6);
        CHECK(w.chase.step() >= 4);
    }
    {   // a film for ten minutes, then a game: the next try would be due in a minute, but fewer pictures than before are a reason of their own
        World w{0.5, 1, 60};
        w.run(600);
        w.work = 4, w.rest = 7, w.hz = 120;
        w.run(4);
        CHECK(w.chase.step() >= 4);
    }
    {   // the worst case: the pictures become half as many again and back every three seconds, for five minutes. A try cannot tell that from its own effect
        // then, so it is wrong now and then; it may cost a sixth of the time at the top, not more
        World w{0.4, 20, 120};
        for (int n = 0; n < 100; ++n) w.rest = n & 1 ? 20 : 12, w.run(3);
        CHECK(w.chase.tries() <= 50 && w.share(kChaseTop) < 0.17);
    }
    {   // every step costs a little: it does not slide away from the panel's rate one harmless step at a time
        World w{1, 7.4, 120};
        w.run(1);
        w.work = 1.2;                                           // below the panel's rate once, so that there is a try
        w.run(3);
        w.work = 1;
        w.run(200);
        CHECK(w.chase.step() == 3 && w.rate(10) > 111);
    }
    {   // a slow game, 15 a second, counts too
        World w{15, 15, 120};
        w.run(8);
        CHECK(w.chase.step() >= 4);
    }
    {   // the counters run over, times are equal, a clock stands still: no step out of range and no division by nothing
        Chase c;
        uint32_t seed = 7;
        uint64_t now = 0, shown = 0;
        uint32_t pictures = ~0u - 50;
        for (int n = 0; n < 400000; ++n) {
            seed = seed * 1103515245 + 12345;
            const uint32_t r = seed >> 16;
            now += r % 90;
            if (r & 3) pictures += r % 3, shown += r % 5 ? r % 30000 : 0;
            CHECK(c.next({now, pictures, shown, r % 7 ? 120u : 0u, r % 1000, r % 500 != 0}) <= kChaseTop);
        }
    }
    std::puts("picture_chase: ok");
}

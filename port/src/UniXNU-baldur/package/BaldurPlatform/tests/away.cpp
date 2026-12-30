// SPDX-License-Identifier: BSD-2-Clause-Patent
// Away.h: whoever comes last ends the record, once, in every order; and two threads that meet at the end of the wait agree who was late.
#include "../Away.h"
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <thread>
using namespace baldur_away;
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

int main()
{
    Away a;
    CHECK(!a.back());                                           // nobody was away
    a.begin(); CHECK(a.back() && !a.back());                    // the usual way
    a.begin(), a.another(); CHECK(!a.back() && a.back());       // the radio is late: the sleep's own end does not end the record
    a.begin(); CHECK(a.back()); a.another(); CHECK(a.back());   // it was done just before it was counted: the record ends all the same
    a.begin(), a.another(), a.begin(); CHECK(a.back());         // a new sleep starts anew

    Turn t;
    CHECK(!t.finish());
    t.begin(); CHECK(t.waiting() && t.finish() && !t.waiting() && !t.giveUp());     // in time
    t.begin(); CHECK(t.giveUp() && !t.finish());                                    // late
    unsigned late = 0;
    for (unsigned round = 0; round < 20000; ++round) {
        t.begin(), a.begin();
        std::atomic<unsigned> ended{0};
        std::atomic<bool> go{false};
        std::thread radio([&] { while (!go) {} if (!t.finish() && a.back()) ++ended; });
        go = true;
        for (unsigned n = 0; n < round % 97 && t.waiting(); ++n) {}
        if (t.giveUp()) ++late, a.another();
        if (a.back()) ++ended;
        radio.join();
        CHECK(ended >= 1 && !a.back());                         // ended, and nobody is left behind
    }
    std::printf("away: good, late %s\n", late ? "at times" : "never");
}

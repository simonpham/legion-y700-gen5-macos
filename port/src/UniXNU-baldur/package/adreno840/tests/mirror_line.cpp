// SPDX-License-Identifier: MIT
// MirrorLine.h with real threads: programs that ask, a GPU with a few places that works one after the other, and events that come late.
//   clang++ -std=c++20 -fsanitize=thread -o /tmp/mirror_line tests/mirror_line.cpp && /tmp/mirror_line
#include "../MirrorLine.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <thread>
#include <vector>

#define CHECK(x) do { if (!(x)) { printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); exit(1); } } while (0)
using namespace std::chrono_literals;
enum { Busy = -1, GivenUp = -2, Lost = 7, Refused = 9 };

struct Event { std::atomic<bool> here{false}; };
struct Job {
    Job *next = nullptr;
    bool sent = false, waits = false;
    int status = 0;
    int number = 0, answer = 0;
    Event *event = nullptr;
};
struct Gpu {                                            // shared by all clients; as gCopyLock and the ring
    std::mutex lock;
    std::condition_variable moved;
    std::vector<int> line;                              // in the order given
    size_t done = 0, places = 4, held = 0;
    bool stuck = false;
} gpu;
struct Kernel {
    std::mutex mutex;
    std::condition_variable woken;
    std::vector<std::pair<int, int>> told;
    std::atomic<int> awaited{0}, looks{0};
    std::atomic<uint64_t> clock{0};                     // moves by what a look and a pause take
    std::atomic<unsigned> look{0};
    void lock() { mutex.lock(); }
    void unlock() { mutex.unlock(); }
    void sleep() { std::unique_lock<std::mutex> l(mutex, std::adopt_lock); woken.wait_for(l, 50ms); l.release(); }
    void wake() { woken.notify_all(); }
    void pause() { ++clock; std::this_thread::sleep_for(50us); }
    uint64_t ms() { return clock; }
    int give(Job &j)
    {
        CHECK(!j.sent);
        if (j.answer == Refused) return Refused;
        std::lock_guard<std::mutex> l(gpu.lock);
        if (gpu.held == gpu.places) return clock += look, ++looks, Busy;
        ++gpu.held, gpu.line.push_back(j.number), gpu.moved.notify_all();
        return 0;
    }
    void await(Job &j, const bool &closed)
    {
        ++awaited;
        while (!j.event->here && !__atomic_load_n(&closed, __ATOMIC_ACQUIRE)) std::this_thread::sleep_for(20us);
    }
    int end(Job &j)
    {
        std::unique_lock<std::mutex> l(gpu.lock);
        size_t at = 0;
        while (gpu.line[at] != j.number) ++at;
        gpu.moved.wait(l, [&] { return gpu.done > at; });
        --gpu.held;
        return j.answer;
    }
    void finish(Job &j) { std::lock_guard<std::mutex> l(mutex); told.push_back({j.number, j.status}); delete &j; }
};
using Client = baldur_mirror::Line<Kernel, Job, Busy, GivenUp>;

static void fresh(size_t places) { gpu.line.clear(), gpu.done = gpu.held = 0, gpu.places = places, gpu.stuck = false; }
static void work(int count = 1 << 30)                   // the GPU goes on by so many jobs, at most to the end of its line
{
    std::lock_guard<std::mutex> l(gpu.lock);
    while (count-- && gpu.done < gpu.line.size()) ++gpu.done;
    gpu.moved.notify_all();
}
template <class What> static void until(What what) { for (int i = 0; i < 20000; ++i) { if (what()) return; std::this_thread::sleep_for(100us); } CHECK(!"in time"); }
static Job *job(int number, Event *event = nullptr, int answer = 0) { auto *j = new Job; j->number = number, j->event = event, j->waits = event, j->answer = answer; return j; }
static size_t given() { std::lock_guard<std::mutex> l(gpu.lock); return gpu.line.size(); }
static size_t held() { std::lock_guard<std::mutex> l(gpu.lock); return gpu.held; }
static size_t told(Client &c) { std::lock_guard<std::mutex> l(c.kernel.mutex); return c.kernel.told.size(); }

int main()
{
    {   // A plain request is in the GPU's line before it is answered. One behind a job that waits is not, and the order stays.
        fresh(4);
        Client c;
        CHECK(c.put(job(1)) && given() == 1 && c.put(job(2)) && given() == 2);
        Event late;
        CHECK(c.put(job(3, &late)) && given() == 2 && c.put(job(4)) && given() == 2);
        std::thread t([&] { c.run(); });
        work();
        until([&] { return c.kernel.awaited == 1; });
        std::this_thread::sleep_for(5ms);
        CHECK(given() == 2);
        late.here = true;
        until([&] { return given() == 3; });
        CHECK(c.put(job(5)));                           // 4 has not been given yet: 5 stays behind it
        for (int i = 0; i < 3; ++i) { const size_t want = 3 + size_t(i); until([&] { return given() >= want; }); work(); }
        until([&] { work(); return given() == 5; });
        work();
        c.close();
        t.join();
        CHECK(gpu.line == (std::vector<int>{1, 2, 3, 4, 5}) && c.kernel.told.size() == 5 && c.kernel.awaited == 1);
        for (int i = 0; i < 5; ++i) CHECK(c.kernel.told[size_t(i)] == std::make_pair(i + 1, 0));
        Job *const after = job(6);
        CHECK(!c.put(after) && given() == 5);
        delete after;
    }
    puts("ok  the order, and who waits");
    for (const unsigned look : {0u, 100u}) {
        // Refused and lost ones are told like the others. No room: the thread gives it when there is some, and gives up after two seconds, however long a look takes.
        fresh(1);
        Client c;
        std::thread t([&] { c.run(); });
        CHECK(c.put(job(1)) && c.put(job(2)) && c.put(job(3, nullptr, Refused)) && c.put(job(4, nullptr, Lost)));
        CHECK(given() == 1);
        until([&] { work(); return given() == 3; });
        work();
        until([&] { return held() == 0; });
        gpu.lock.lock(), gpu.held = 1, gpu.lock.unlock();       // another client has the only place, and keeps it
        c.kernel.look = look, c.kernel.clock = 0, c.kernel.looks = 0;
        CHECK(c.put(job(5)));
        until([&] { c.kernel.lock(); const bool all = c.kernel.told.size() == 5; c.kernel.unlock(); return all; });
        CHECK(c.kernel.clock >= 2000 && c.kernel.clock < 2300 && (look ? c.kernel.looks < 25 : c.kernel.looks > 1900));
        c.close();
        t.join();
        CHECK(c.kernel.told == (std::vector<std::pair<int, int>>{{1, 0}, {2, 0}, {3, Refused}, {4, Lost}, {5, GivenUp}}));
    }
    puts("ok  refused, lost, no room");
    {   // Closed while an event never comes: what was asked is still done and told, then the thread leaves.
        fresh(4);
        Client c;
        Event never;
        std::thread t([&] { c.run(); });
        CHECK(c.put(job(1, &never)) && c.put(job(2)));
        until([&] { return c.kernel.awaited == 1; });
        c.close();
        until([&] { work(); return held() == 0 && given() == 2; });
        t.join();
        CHECK(c.kernel.told.size() == 2);
    }
    puts("ok  closed");
    {   // Three clients, two askers each, 3000 jobs, a GPU with four places.
        fresh(4);
        static Client c[3];
        static Event events[3][2][500];
        std::atomic<bool> stop{false};
        std::vector<std::thread> all, runs;
        for (int i = 0; i < 3; ++i) runs.emplace_back([i] { c[i].run(); });
        std::thread worker([&] { while (!stop) work(1); });
        for (int i = 0; i < 3; ++i) for (int k = 0; k < 2; ++k) all.emplace_back([i, k] {
            for (int n = 0; n < 500; ++n) {
                Event *const e = n % 7 == 3 ? &events[i][k][n] : nullptr;
                CHECK(c[i].put(job(i * 1000000 + k * 10000 + n, e, n % 11 == 5 ? Lost : n % 13 == 1 ? Refused : 0)));
                if (e) e->here = true;
            }
        });
        for (auto &t : all) t.join();
        for (int i = 0; i < 3; ++i) until([&] { return told(c[i]) == 1000; });
        for (auto &one : c) one.close();
        for (auto &t : runs) t.join();
        stop = true;
        worker.join();
        for (auto &one : c) {
            int last[2] = {-1, -1};
            for (auto [number, status] : one.kernel.told) {
                const int k = number / 10000 % 100, n = number % 10000;
                CHECK(n == last[k] + 1 && status == (n % 11 == 5 ? Lost : n % 13 == 1 ? Refused : 0));
                last[k] = n;
            }
        }
        // The GPU got each asker's in its order as well.
        int last[3][2] = {{-1, -1}, {-1, -1}, {-1, -1}};
        for (int number : gpu.line) { int &l = last[number / 1000000][number / 10000 % 100]; CHECK(number % 10000 > l); l = number % 10000; }
        CHECK(held() == 0);
    }
    puts("ok  three clients at once");
}

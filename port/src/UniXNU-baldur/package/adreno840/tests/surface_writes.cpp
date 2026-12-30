// SPDX-License-Identifier: BSD-2-Clause-Patent
// SurfaceWrites.h against a model of Apple's IOSurface, as its machine code in macOS 27.3 (26C5035r) does it: lockSurface -> synchronize_device_caches.
#include "../SurfaceWrites.h"
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <vector>

#define CHECK(x) do { if (!(x)) { printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); exit(1); } } while (0)

namespace {
struct Surface;
struct Cache { Surface *surface; int refs; };
struct Surface { Cache *cache = nullptr, *current = nullptr; int refs = 1; };

int gLive;                       // caches there are
bool gHeld;                      // the table's lock
uint32_t gRetired;
std::vector<uint32_t> gWaits;    // the jobs somebody waited for
std::function<void()> gDuringWait, gBeforeCurrent;

struct Model {
    void *cacheFor(void *s)
    {
        CHECK(!gHeld);
        Surface *const surface = static_cast<Surface *>(s);
        if (!surface->cache) surface->cache = new Cache{surface, 0}, ++surface->refs, ++gLive;
        ++surface->cache->refs;
        return surface->cache;
    }
    void setCurrent(void *c)
    {
        CHECK(!gHeld);
        if (gBeforeCurrent) { const auto f = gBeforeCurrent; gBeforeCurrent = nullptr; f(); }
        Cache *const cache = static_cast<Cache *>(c);
        CHECK(cache->refs > 0);
        cache->surface->current = cache;
    }
    void retain(void *c) { CHECK(gHeld && static_cast<Cache *>(c)->refs > 0); ++static_cast<Cache *>(c)->refs; }
    void release(void *c)
    {
        CHECK(!gHeld);
        Cache *const cache = static_cast<Cache *>(c);
        CHECK(cache->refs > 0);
        if (--cache->refs) return;
        Surface *const surface = cache->surface;
        surface->cache = nullptr;
        if (surface->current == cache) surface->current = nullptr;
        --surface->refs, --gLive;
        delete cache;
    }
    uint32_t retired() { CHECK(!gHeld); return gRetired; }
    void wait(uint32_t fence)
    {
        CHECK(!gHeld);
        if (int32_t(gRetired - fence) >= 0) return;
        gWaits.push_back(fence);
        if (gDuringWait) { const auto f = gDuringWait; gDuringWait = nullptr; f(); }
        if (int32_t(gRetired - fence) < 0) gRetired = fence;
    }
    void lock() { CHECK(!gHeld); gHeld = true; }
    void unlock() { CHECK(gHeld); gHeld = false; }
};
using Writes = baldur_surface::Writes<Model>;

// IOSurfaceLock, for writing unless `reads`: false if it got the surface while job `fence` was still at it.
bool lockSees(Writes &writes, Surface &surface, uint32_t fence, bool reads = false)
{
    if (Cache *const cache = surface.current) {
        ++cache->refs;
        surface.current = nullptr;
        writes.control(cache, baldur_surface::PageOff, false);
        writes.control(cache, baldur_surface::Wait, reads);
        writes.control(cache, baldur_surface::Release, false);
    } else if (Cache *const every = reads ? nullptr : surface.cache) {      // all the caches it has: here there is one
        ++every->refs;
        writes.control(every, baldur_surface::Wait, false);
        writes.control(every, baldur_surface::Release, false);
    }
    return int32_t(gRetired - fence) >= 0;
}
void begin() { gRetired = 100; gWaits.clear(); gDuringWait = nullptr; gBeforeCurrent = nullptr; }
}  // namespace

int main()
{
    static Writes writes{};
    {   // A job that is still writing: the lock waits for it, once.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, true));
        CHECK(gRetired == 100 && lockSees(writes, s, 101));
        CHECK(gWaits == std::vector<uint32_t>{101});
        CHECK(lockSees(writes, s, 101) && gWaits.size() == 1);
        CHECK(!writes.reap() && gLive == 0 && s.refs == 1);
    }
    {   // A job that has finished: nobody waits, and nothing holds the surface.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, true));
        gRetired = 101;
        CHECK(!writes.reap() && gLive == 0 && s.refs == 1 && !s.current);
        CHECK(lockSees(writes, s, 101) && gWaits.empty());
    }
    {   // The next picture into the same surface, also after a lock has taken the cache off it.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, true) && writes.used(&s, 103, true) && writes.table.count == 1);
        gRetired = 101;
        CHECK(writes.reap());
        CHECK(lockSees(writes, s, 103));
        CHECK(writes.used(&s, 104, true));
        CHECK(lockSees(writes, s, 104) && gWaits == (std::vector<uint32_t>{103, 104}));
        CHECK(!writes.reap() && gLive == 0 && s.refs == 1);
    }
    {   // Jobs of two threads arrive the other way round: the later job counts.
        begin();
        Surface s;
        CHECK(writes.used(&s, 105, true) && writes.used(&s, 104, true));
        CHECK(lockSees(writes, s, 105) && gWaits == std::vector<uint32_t>{105});
        CHECK(!writes.reap() && gLive == 0);
    }
    {   // A new job while a lock waits: this lock waits only for the one before it, the next lock for the new one.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, true));
        gDuringWait = [&] { CHECK(writes.used(&s, 102, true)); };
        CHECK(lockSees(writes, s, 101) && gWaits == std::vector<uint32_t>{101});
        CHECK(lockSees(writes, s, 102) && gWaits == (std::vector<uint32_t>{101, 102}));
        CHECK(!writes.reap() && gLive == 0 && s.refs == 1);
    }
    {   // The job ends, and somebody tidies up, before the cache is current: the lock asks a cache without a job and goes on.
        begin();
        Surface s;
        gBeforeCurrent = [&] { gRetired = 101; CHECK(!writes.reap()); };
        CHECK(writes.used(&s, 101, true));
        CHECK(lockSees(writes, s, 101) && gWaits.empty());
        CHECK(writes.table.count == 0 && gLive == 0 && s.refs == 1);
    }
    {   // More surfaces than there is room for: the caller hears of it, and nothing is lost.
        begin();
        static Surface many[baldur_surface::Table::Most + 1];
        for (unsigned i = 0; i < baldur_surface::Table::Most; ++i) CHECK(writes.used(&many[i], 101 + i, true));
        CHECK(!writes.used(&many[baldur_surface::Table::Most], 300, true) && many[baldur_surface::Table::Most].refs == 1);
        CHECK(writes.used(&many[3], 300, true));
        gRetired = 101 + 50;
        CHECK(writes.reap() && writes.table.count == baldur_surface::Table::Most - 50);
        gRetired = 300;
        CHECK(!writes.reap() && gLive == 0);
        for (const Surface &s : many) CHECK(s.refs == 1 && !s.current);
    }
    {   // A job that only reads: a lock for writing waits for it, one for reading does not.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, false) && !s.current);
        CHECK(!lockSees(writes, s, 101, true) && gWaits.empty());
        CHECK(lockSees(writes, s, 101) && gWaits == std::vector<uint32_t>{101});
        CHECK(!writes.reap() && gLive == 0 && s.refs == 1);
    }
    {   // Written by one job, read by the next: a lock for reading waits for the first, one for writing for the second.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, true) && writes.used(&s, 102, false) && writes.table.count == 1);
        CHECK(lockSees(writes, s, 101, true) && gRetired == 101 && gWaits == std::vector<uint32_t>{101});
        CHECK(writes.reap());
        CHECK(lockSees(writes, s, 102) && gWaits == (std::vector<uint32_t>{101, 102}));
        CHECK(!writes.reap() && gLive == 0);
    }
    {   // The same when nobody locked it for reading in between; and read by one job, written by the next.
        begin();
        Surface s;
        CHECK(writes.used(&s, 101, true) && writes.used(&s, 102, false));
        CHECK(lockSees(writes, s, 102) && gWaits == std::vector<uint32_t>{102});
        CHECK(writes.used(&s, 103, false) && writes.used(&s, 104, true));
        CHECK(lockSees(writes, s, 104, true) && gWaits == (std::vector<uint32_t>{102, 104}));
        CHECK(!writes.reap() && gLive == 0 && s.refs == 1);
    }
    {   // The numbers of the jobs start again at zero.
        begin();
        gRetired = 0xfffffffeu;
        Surface s;
        CHECK(writes.used(&s, 2, true));
        CHECK(writes.reap());
        CHECK(lockSees(writes, s, 2) && gWaits == std::vector<uint32_t>{2} && gRetired == 2);
        CHECK(!writes.reap() && gLive == 0);
    }
    puts("surface_writes: PASS");
    return 0;
}

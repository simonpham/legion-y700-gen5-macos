// SPDX-License-Identifier: BSD-2-Clause-Patent
// Which pictures the GPU is still writing or reading, for whoever locks one of them.
//
// A program draws into an IOSurface, waits until its job is "scheduled" and then locks the surface to read it: IOSurfaceLock waits for the GPU. In the
// kernel IOSurface::lockSurface asks the surface's current "device cache" for that (synchronize_device_caches): it keeps a reference, takes the cache off
// the surface, and holding no lock calls the control function the GPU's driver has put there: page off, wait, and let go of the reference. Apple's driver
// makes a cache current with every job that writes the surface. We had none, so nothing waited, and the Metal driver called a job scheduled only when it
// was finished: Flutter's drawing thread stood still for 22 to 26 ms in every picture.
//
// A lock for writing waits for the jobs that only read the surface as well, or they would see the new pixels. Apple's kernel does that without a current
// cache: it asks every cache the surface has. So a job that reads leaves its number with the cache and does not make it current, and a lock for reading,
// which only asks the current one and says that it reads, passes such a job by.
//
// Free of IOKit: tests/surface_writes.cpp runs exactly this code against a model of IOSurface. Kernel brings:
//   void *cacheFor(void *surface)       the surface's cache of this driver with the control function in it, a reference is ours; nullptr: none to be had
//   void setCurrent(void *cache)        the next lock of the surface asks it
//   void retain(void *cache)            one more reference; called with the lock below held
//   void release(void *cache)           one reference; the last one takes the cache off its surface. Never called with the lock below held.
//   uint32_t retired()                  every job up to this one is over, and the processor sees what they wrote
//   void wait(uint32_t fence)           returns when that is true for this job
//   void lock(), unlock()               around the table, held for a few instructions
#ifndef BALDUR_SURFACE_WRITES_H
#define BALDUR_SURFACE_WRITES_H
#include <stdint.h>

namespace baldur_surface {

// What IOSurfaceDeviceCache asks its control function. 4 (the cache is gone) and the ones about purging want nothing from us.
enum : uint32_t { PageOff = 0, Wait = 2, Release = 3 };

struct Table {
    static constexpr unsigned Most = 128;
    struct Entry { void *cache; uint32_t fence, write; bool writes; };      // the last job of all, the last one that writes, if there is one
    Entry entries[Most];
    unsigned count;

    Entry *find(const void *cache)
    {
        for (unsigned i = 0; i < count; ++i) if (entries[i].cache == cache) return &entries[i];
        return nullptr;
    }
    // Takes out what is finished, at most `room` of them.
    unsigned finished(uint32_t retired, void **out, unsigned room)
    {
        unsigned n = 0;
        for (unsigned i = 0; i < count && n < room;) {
            if (int32_t(retired - entries[i].fence) < 0) { ++i; continue; }
            out[n++] = entries[i].cache;
            entries[i] = entries[--count];
        }
        return n;
    }
};

template <class Kernel>
struct Writes {
    Kernel kernel;
    Table table;

    // Job `fence` is in the GPU's line and writes this surface, or only reads it. False: nobody will wait for it, the caller has to.
    bool used(void *surface, uint32_t fence, bool writes)
    {
        void *const cache = kernel.cacheFor(surface);
        if (!cache) return false;
        kernel.lock();
        Table::Entry *const known = table.find(cache);
        const bool room = known || table.count < Table::Most;
        if (known) {
            if (int32_t(fence - known->fence) > 0) known->fence = fence;
            if (writes && (!known->writes || int32_t(fence - known->write) > 0)) known->write = fence, known->writes = true;
        } else if (room) {
            kernel.retain(cache);                   // the table's own: the job may be over, and reap() be through, before the next line
            table.entries[table.count++] = {cache, fence, fence, writes};
        }
        kernel.unlock();
        if (room && writes) kernel.setCurrent(cache);       // after the entry: whoever finds the cache finds the job
        kernel.release(cache);
        return room;
    }
    // The control function. `reads`: with Wait, the lock is one for reading.
    void control(void *cache, uint32_t what, bool reads)
    {
        if (what == Release) return kernel.release(cache);
        if (what != Wait) return;
        kernel.lock();
        const Table::Entry *const entry = table.find(cache);
        const bool wait = entry && (!reads || entry->writes);
        const uint32_t fence = !wait ? 0 : reads ? entry->write : entry->fence;
        kernel.unlock();
        if (wait) kernel.wait(fence);
    }
    // Lets go of what is finished. True: some are still in use.
    bool reap()
    {
        for (;;) {
            void *done[16];
            const uint32_t retired = kernel.retired();
            kernel.lock();
            const unsigned n = table.finished(retired, done, sizeof done / sizeof done[0]);
            const bool more = table.count != 0;
            kernel.unlock();
            for (unsigned i = 0; i < n; ++i) kernel.release(done[i]);
            if (n < sizeof done / sizeof done[0]) return more;
        }
    }
};

}  // namespace baldur_surface
#endif

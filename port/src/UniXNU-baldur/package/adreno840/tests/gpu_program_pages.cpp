// SPDX-License-Identifier: MIT
// What a program maps of the GPU's memory is whole pages of its own, 16 KiB, on a kernel of 4 KiB pages (scripts/baldur_adreno_memory.py): a view that
// ended inside one could not be mapped. The GPU sees the bytes that were asked for. Built and run by driver.sh, over the driver's own memory and pool.
#include "driver_bench.h"
#include "NativeAdrenoPool.h"
#include <cstdio>
constexpr size_t Page=16384;
// What BaldurGpuTurn's and the client's views are made of: the runs of a grant, or the backing's spans. In all a whole number of a program's pages.
static size_t total(const NativeAdrenoPhysicalSpan *s,size_t count) {size_t n=0;for(size_t i=0;i<count;++i) {CHECK(s[i].offset==n);n+=s[i].bytes;}return n;}
static size_t total(const NativeAdrenoPoolGrant *g) {size_t n=0;for(uint32_t i=0;i<g->count;++i)n+=g->runs[i].bytes;CHECK(n==g->bytes);return n;}
int main()
{
    gPhysBase=0;gPhysSize=UINT64_C(0x80000000);
    const uint64_t P=UINT64_C(0xbab00000);
    unsigned made=0;
    for(const bool pool:{false,true}) {
        if(pool)CHECK(!native_adreno_pool_add(P,UINT64_C(8)<<20));
        const uint32_t free=native_adreno_pool_state[2];
        for(const size_t bytes:{size_t(4096),size_t(8192),size_t(12288),size_t(16384),size_t(20480),size_t(65536),size_t(69632),size_t(1)<<20}) {
            const size_t whole=(bytes+Page-1)/Page*Page;
            CHECK(NativeAdrenoMemory::backingAllocationBytes(bytes)==whole);
            for(const bool before:{false,true}) {                  // prepared outside the driver's lock, or made under it
                NativeAdrenoSystemPages pages{};
                if(before)CHECK(!NativeAdrenoMemory::prepareSystem(bytes,true,&pages,40) && pages.bytes==bytes && pages.backing_bytes==whole);
                NativeAdrenoMemory m;
                CHECK(!m.allocateSystem(bytes,40,bytes,true,before?&pages:nullptr));
                CHECK(!pages.held() && m.bytes()==bytes && m.backingBytes()==whole && (m.poolGrant()!=nullptr)==pool && (m.descriptor()!=nullptr)==!pool);
                CHECK(total(m.spans(),m.spanCount())==bytes && total(m.backingSpans(),m.backingSpanCount())==whole);   // the GPU's tables, the program's view
                CHECK(pool?total(m.poolGrant())==whole:m.descriptor()->getLength()==whole);
                for(size_t i=0;i<m.spanCount();++i)CHECK(m.spans()[i].physical==m.backingSpans()[i].physical);
                CHECK(m.publishForDevice(0,bytes,true)==kIOReturnSuccess && m.publishForDevice(0,bytes+4096,true)==kIOReturnBadArgument);
                if(before) {NativeAdrenoSystemPages freed{};CHECK(!m.releaseSystemInto(&freed) && freed.held());NativeAdrenoMemory::discardSystem(&freed);}
                else CHECK(!m.release());
                CHECK(!m.backed() && !m.spanCount() && !m.backingSpanCount() && native_adreno_pool_state[2]==free);
                ++made;
            }
            // One physical run, as a client asks for it: its view is made of the backing's spans.
            NativeAdrenoMemory one;
            CHECK(!one.allocate(bytes,40,true,bytes) && one.spanCount()==1 && one.backingSpanCount()==1);
            CHECK(one.spans()[0].bytes==bytes && one.backingSpans()[0].bytes==whole && !one.release());
        }
    }
    // The pool cannot give the whole of it (4 KiB fewer than it takes): the VM does, and nothing stays taken.
    {
        NativeAdrenoMemory fill,last;
        CHECK(!fill.allocateSystem((size_t(8)<<20)-Page,40,size_t(8)<<20,true) && fill.poolGrant());
        NativeAdrenoPoolGrant *grant=nullptr;
        CHECK(!NativeAdrenoPoolAllocate(4096,UINT64_C(1)<<40,true,&grant));
        CHECK(!last.allocateSystem(4096,40,4096,true) && !last.poolGrant() && last.descriptor()->getLength()==Page && !last.release());
        NativeAdrenoPoolRelease(grant);
        CHECK(!last.allocateSystem(4096,40,4096,true) && last.poolGrant() && !last.release() && !fill.release());
    }
    CHECK(fixture.live.empty());
    std::printf("program pages: %u buffers of 8 sizes, each view whole pages of 16 KiB\n",made);
    return 0;
}

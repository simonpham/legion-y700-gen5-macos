// SPDX-License-Identifier: MIT
// BaldurGpuCopy.inc over the driver's own address spaces, imports, ring and submissions, as gpu_turn_driver.cpp. Built and run by driver.sh.
#include "turn_bench.h"
static void (*gWait)(uint32_t fence);
void surfaceWaitFence(uint32_t fence) {CHECK(!g_lock_held());if(gWait)gWait(fence);}
#include "BaldurGpuCopy.inc"

// What the driver asks of the processors' caches, by the memory's first page: bytes cleaned, and bytes cleaned and thrown away.
static std::map<uint64_t,std::pair<size_t,size_t>> gCaches;
IOReturn NativeAdrenoMaintainPhysicalSpans(const NativeAdrenoPhysicalSpan *spans,size_t count,size_t,size_t bytes,NativeAdrenoCacheOperation op)
{CHECK(count);auto &c=gCaches[spans[0].physical];(op==NativeAdrenoClean?c.first:c.second)+=bytes;return kIOReturnSuccess;}
static NativeAdrenoGpuContext gContext;
static Path *p;
static void bring()
{
    p=new Path;gCopies.~CopyState();new (&gCopies) CopyState;g=Published{};gContext=NativeAdrenoGpuContext{};gLog.clear();gWhileAsleep=nullptr;gWait=nullptr;
    bringPath(*p);
    g.submit=&p->submit;g.clock=ringclock;g.lock=IOLockAlloc();g.wake_lock=IOLockAlloc();g.context=&gContext;g.published=true;gCopyLock=IOLockAlloc();
}
// A 3040 x 1904 picture, whole, into the middle of a 1920 x 1080 one.
constexpr uint64_t kSmall=8306688;
static baldur_gputurn::Copy middle()
{
    using baldur_gputurn::Kind;
    return {{0,12160,3040,1904,Kind::eight,true},{0,7680,1920,1080,Kind::eight,true},{0,0,3040,1904},{98,0,1724,1080},true,false,0,0};
}
static baldur_gputurn::Copy border() {auto c=middle();c.fill=true;c.smooth=false;c.target={0,0,98,1080};return c;}
static IOReturn give(IOMemoryDescriptor *from,IOMemoryDescriptor *to,CopyTicket *t,const baldur_gputurn::Copy &c=middle())
{
    IOLockLock(gCopyLock);
    const IOReturn status=copyGive(c,c.fill?nullptr:from,to,t);
    IOLockUnlock(gCopyLock);
    return status;
}
static uint64_t gTicks=5000;
static void drawn(const CopyTicket &t) {auto *w=reinterpret_cast<uint64_t *>(static_cast<uint8_t *>(gCopies.commands.mapping())+CopyState::TimesAt)+t.slot*8;w[0]=gTicks;w[1]=gTicks+=1920;}
static void over(const CopyTicket &t) {fencemem[1]=t.fence;cp.regs[0x0806]=p->ring.writePointer();}
static IOReturn finish(const CopyTicket &t,uint32_t *us=nullptr) {uint32_t none;drawn(t);over(t);return copyEnd(t,us?us:&none);}
static auto restart=[](void *,NativeAdrenoRing *ring,uint32_t completed)->IOReturn {return ring->restart(completed);};

int main()
{
    {
        bring();
        IOMemoryDescriptor *from=surface(),*to=surface(kSmall);
        CopyTicket one{},two{};
        IOReturn status=give(from,to,&one);
        printf("  %s",gLog.c_str());
        CHECK(!status && one.fence && g.submit->outstanding()==1);
        NativeAdrenoVm *vm=gCopies.space->vm();
        uint64_t at[5];
        CHECK(vm->occupant(0x110000000,at) && at[1]==kPicture && vm->occupant(0x170000000,at) && at[1]==kSmall);
        uint64_t where=0;size_t bytes=0;unsigned rights=0;
        CHECK(!vm->describe(gCopies.from[0].handle,&where,&bytes,&rights) && where==0x110000000 && rights==ArmSmmu4KRead);
        CHECK(!vm->describe(gCopies.to[0].handle,&where,&bytes,&rights) && where==0x170000000 && rights==(ArmSmmu4KRead|ArmSmmu4KWrite));
        uint32_t want[baldur_gputurn::kWords];
        const uint32_t n=baldur_gputurn::build(baldur_mirror::placed(middle(),0x110000000,0x170000000,0x100000000+CopyState::TimesAt+one.slot*64),want);
        CHECK(n && !std::memcmp(static_cast<uint8_t *>(gCopies.commands.mapping())+one.slot*4096,want,n*4));
        bool found=false;
        for(unsigned i=0;i+3<8192;++i)found=found || (ringmem[i]==0+one.slot*4096 && ringmem[i+1]==1 && (ringmem[i+2]&0xfffff)==n);
        CHECK(found && p->ring.table()==vm->ttbr0());
        // The next one does not wait for it, and each is told its own end, in whatever order they are asked.
        gCaches.clear();
        CHECK(!give(from,to,&two,border()) && two.slot!=one.slot && two.fence==one.fence+1 && g.submit->outstanding()==2);
        const uint32_t edge=baldur_gputurn::build(baldur_mirror::placed(border(),0,0x170000000,0x100000000+CopyState::TimesAt+two.slot*64),want);
        CHECK(edge && edge<n && !std::memcmp(static_cast<uint8_t *>(gCopies.commands.mapping())+two.slot*4096,want,edge*4));
        uint32_t us=0;
        drawn(one);drawn(two);
        over(two);(void)g.submit->retireCompleted();
        // The border: the target leaves the processors' caches before the GPU writes. Then both copies are over: its old lines are thrown away, once for both.
        CHECK(gCaches.size()==1 && gCaches[to->physical_base]==std::make_pair(size_t(0),size_t(2*kSmall)));
        CHECK(!copyEnd(two,&us) && us==100 && !copyEnd(one,&us) && us==100);
        // Waiting is somebody else's business; what is over then is over.
        static CopyTicket late;
        CHECK(!give(from,to,&late));
        gWait=[](uint32_t fence) {CHECK(fence==late.fence);drawn(late);over(late);};
        CHECK(!copyEnd(late,&us) && us==100);gWait=nullptr;
        // A picture's source is cleaned once, for the GPU to see what the processors wrote, and nothing of it is thrown away.
        (void)g.submit->retireCompleted();gCaches.clear();
        CHECK(!give(from,to,&late) && !finish(late));(void)g.submit->retireCompleted();
        CHECK(gCaches.size()==2 && gCaches[from->physical_base]==std::make_pair(size_t(kPicture),size_t(0)) && gCaches[to->physical_base]==std::make_pair(size_t(0),size_t(2*kSmall)));
        puts("ok  a copy's way through the driver, and one behind it");
    }
    {   // No room in the line, and room again. A copy that never ended keeps its place.
        bring();
        IOMemoryDescriptor *from=surface(),*to=surface(kSmall);
        CopyTicket t[9]{};
        uint32_t us=0;
        for(int i=0;i<8;++i)CHECK(!give(from,to,&t[i]));
        CHECK(give(from,to,&t[8])==kIOReturnBusy && !gCopies.dead);
        for(int i=0;i<8;++i)drawn(t[i]);
        over(t[2]);CHECK(!copyEnd(t[1],&us));
        CHECK(!give(from,to,&t[8]) && t[8].slot==t[1].slot);
        CHECK(copyEnd(t[5],&us)==kIOReturnTimeout && give(from,to,&t[1])==kIOReturnBusy);     // given up, but the GPU may still get to it
        drawn(t[8]);over(t[8]);
        CHECK(!give(from,to,&t[1]) && t[1].slot==t[5].slot);                               // it did: nobody asks for it any more
        for(int i:{0,1,2,3,4,6,7,8})CHECK(!finish(t[i]));
        for(int i=0;i<300;++i) {CopyTicket x{};CHECK(!give(from,to,&x,i%3?middle():border()) && !finish(x,&us) && us==100);}
        puts("ok  eight at once, and 300 one after the other");
        // A display's pictures: many sources and targets, each mapped once; more than there is room for: the one used longest ago goes.
        IOMemoryDescriptor *s[3]={surface(),surface(),surface()},*d[6]={surface(kSmall),surface(kSmall),surface(kSmall),surface(kSmall),surface(kSmall),surface(kSmall)};
        for(int i=0;i<12;++i) {CopyTicket x{};clock_us+=8000;CHECK(!give(s[i%3],d[i%6],&x) && !finish(x));}
        const unsigned looked=fixture.segment_calls,live=fixture.imports_live;
        for(int i=0;i<60;++i) {CopyTicket x{};clock_us+=8000;CHECK(!give(s[i%3],d[i%6],&x) && !finish(x));}
        CHECK(fixture.segment_calls==looked && fixture.imports_live==live);
        for(int i=0;i<40;++i) {
            IOMemoryDescriptor *a=surface(),*b=surface(kSmall);
            CopyTicket x{};clock_us+=8000;
            CHECK(!give(a,b,&x) && !finish(x));
            a->release();b->release();
            CHECK(fixture.imports_live<=live+CopyState::Sources+CopyState::Targets);
        }
        // One pair that is used all the time keeps its places while others come and go.
        {CopyTicket x{};CHECK(!give(s[0],d[0],&x) && !finish(x));}
        for(int i=0;i<40;++i) {
            IOMemoryDescriptor *a=surface(),*b=surface(kSmall);
            CopyTicket x{};
            const unsigned before=fixture.segment_calls;
            clock_us+=8000;CHECK(!give(s[0],b,&x) && !finish(x));
            const unsigned one=fixture.segment_calls;
            clock_us+=8000;CHECK(!give(a,d[0],&x) && !finish(x));
            CHECK(one>before && fixture.segment_calls>one);
            clock_us+=8000;const unsigned both=fixture.segment_calls;CHECK(!give(s[0],d[0],&x) && !finish(x) && fixture.segment_calls==both);
            a->release();b->release();
        }
        CHECK(!gCopies.dead);
        // Not used for twenty seconds: one goes with every copy, never the two in use.
        clock_us+=30000000;
        for(int i=0;i<20;++i) {CopyTicket x{};CHECK(!give(s[0],d[0],&x) && !finish(x));}
        unsigned held=0;
        gCopies.pages([&](TurnPages &x) {held+=x.handle!=0;});
        CHECK(held==2);
        // The display is gone: everything is macOS's again, but not under a copy that still runs.
        CopyTicket last{};
        CHECK(!give(s[0],d[0],&last) && !copyForget());
        CHECK(!finish(last) && copyForget() && copyForget());
        for(auto *x:s)CHECK(x->retains==1 && !x->wired);
        for(auto *x:d)CHECK(x->retains==1 && !x->wired);
        CHECK(!give(s[0],d[0],&last) && !finish(last));
        // Every source's place is still being copied from: a seventh has to wait, which is no failure, and nothing of it stays behind.
        CHECK(copyForget());
        IOMemoryDescriptor *m[7];
        CopyTicket w[7]{};
        for(auto *&x:m)x=surface();
        for(int i=0;i<6;++i)CHECK(!give(m[i],d[0],&w[i]));
        CHECK(give(m[6],d[0],&w[6])==kIOReturnBusy && !gCopies.dead && m[6]->retains==1 && !m[6]->wired);
        CHECK(!finish(w[0]) && !give(m[6],d[0],&w[6]) && m[0]->retains==1 && !m[0]->wired);
        for(int i=1;i<7;++i)CHECK(!finish(w[i]));
        CHECK(copyForget());
        for(auto *x:m)CHECK(x->retains==1 && !x->wired);
        puts("ok  surfaces that come, stay, and go");
    }
    {   // The driver is busy for a moment, for long, or not there.
        bring();
        IOMemoryDescriptor *from=surface(),*to=surface(kSmall);
        CopyTicket t{};
        g.retire_in_flight=true;
        const uint64_t began=clock_us;
        CHECK(give(from,to,&t)==kIOReturnBusy && clock_us-began>=100000 && clock_us-began<300000 && !gCopies.dead && from->retains==1 && !from->wired);
        g.retire_in_flight=false;
        CHECK(!give(from,to,&t) && !finish(t));
        g.published=false;CHECK(give(from,to,&t)==kIOReturnNotReady);g.published=true;
        IOMemoryDescriptor *crooked=surface(kSmall);crooked->bytes+=100;
        CHECK(give(nullptr,to,&t)==kIOReturnBadArgument && give(from,nullptr,&t)==kIOReturnBadArgument && give(from,crooked,&t)==kIOReturnBadArgument);
        auto odd=middle();odd.to.stride=7681;CHECK(give(from,to,&t,odd)==kIOReturnBadArgument && !gCopies.dead);
        CHECK(!give(from,to,&t) && !finish(t));
        // No memory: nothing for a second, then again.
        IOMemoryDescriptor *next=surface();
        fixture.prepare_fail=true;CHECK(give(next,to,&t) && gCopies.dead && next->retains==1);fixture.prepare_fail=false;
        CHECK(give(next,to,&t)==kIOReturnAborted);
        clock_us+=1100000;
        CHECK(!give(next,to,&t) && !finish(t));
        bring();
        gContext.fail=kIOReturnNoResources;CHECK(give(from,to,&t) && gLog.find("preparing failed")!=std::string::npos);
        puts("ok  a busy driver, one that is not ready, no memory");
    }
    {   // The GPU is restarted: another's hang leaves a copy to be drawn, its own loses it, the third takes the address space.
        bring();
        IOMemoryDescriptor *from=surface(),*to=surface(kSmall);
        CopyTicket t{};
        uint32_t us=0;
        for(int i=0;i<9;++i)CHECK(!give(from,to,&t) && !finish(t));
        uint32_t other=0;
        const NativeAdrenoSubmitBuffer buffer={gCopies.commands_handle,gCopies.commands_iova,16};
        CHECK(!g.submit->submit(gCopies.space->vm(),&buffer,1,7,&other,&g.clock,true,nullptr,0,nullptr));
        NativeAdrenoRecovery result{};
        CHECK(!give(from,to,&t) && !g.submit->recover(restart,nullptr,&g.clock,&result) && result.fence==other && result.replayed==1);
        CHECK(!finish(t));
        unsigned lost=0;
        for(int i=0;i<3 && !turnSpent(gCopies);++i) {
            CHECK(!give(from,to,&t) && !g.submit->recover(restart,nullptr,&g.clock,&result) && result.fence==t.fence);
            CHECK(copyEnd(t,&us)==kIOReturnAborted);++lost;
        }
        printf("  %u of its own hangs and its address space is given up\n",lost);
        CHECK(turnSpent(gCopies) && give(from,to,&t)==kIOReturnAborted && gCopies.dead);
        clock_us+=9000000;CHECK(give(from,to,&t)==kIOReturnAborted);
        clock_us+=1100000;CHECK(!give(from,to,&t) && !turnSpent(gCopies) && gContext.destroyed==1 && !finish(t));
        CHECK(copyForget() && from->retains==1 && to->retains==1);
        puts("ok  the GPU is restarted");
    }
    puts("ok");
}

// SPDX-License-Identifier: MIT
// BaldurGpuTurn.inc over the driver's own address spaces, imports, ring and submissions, with upstream's software SMMU and command processor
// (driver_bench.h). Built and run by driver.sh.
#include "driver_bench.h"

// ---- what NativeAdrenoPublish.cpp has around the turn ----
enum {THREAD_UNINT=0,THREAD_TIMED_OUT=1,THREAD_AWAKENED=0,NSEC_PER_USEC=1000};
enum : uint64_t {GpuClientVaStart=0x100000000};
static bool gContended;
static inline bool IOLockTryLock(IOLock *l) {if(gContended || l->held)return false;l->held=true;return true;}
static void (*gWhileAsleep)();
static bool g_lock_held();
static int IOLockSleepDeadline(IOLock *l,void *,uint64_t,int)
{CHECK(l->held);l->held=false;clock_us+=200;if(gWhileAsleep)gWhileAsleep();l->held=true;return THREAD_TIMED_OUT;}
static void IOSleep(unsigned ms) {CHECK(!g_lock_held());clock_us+=ms*1000;}
static void clock_interval_to_deadline(uint32_t n,uint32_t,uint64_t *out) {*out=n;}
namespace {
struct FenceWaiter {uint32_t fence;bool armed;FenceWaiter *next,*prev;};
struct Published {
    bool published=false;NativeAdrenoSubmit *submit=nullptr;NativeAdrenoRingClock clock{};IOLock *lock=nullptr;NativeAdrenoGpuContext *context=nullptr;
    uint32_t output_bits=40;IOLock *wake_lock=nullptr;FenceWaiter *waiters=nullptr;bool interrupts=false,wake_by_interrupt=true,retire_in_flight=false;
} g;
bool waitRetireIdleLockedDeadline(uint64_t) {CHECK(g.lock->held);return !g.retire_in_flight;}
void publishSharedStatus() {CHECK(g.lock->held);}
}
#include "BaldurGpuTurn.inc"
static bool g_lock_held() {return g.lock && g.lock->held;}
static baldur_packed::Picture rows(uint64_t offset,uint64_t stride) {baldur_packed::Picture p{};p.bytesPerPixel=4;p.pixels=offset;p.stride=uint32_t(stride);return p;}

static NativeAdrenoGpuContext gContext;
static Path *p;
static void bring()                                       // exposed() with an address space of 36 bits and table switching by the CP
{
    p=new Path;for(TurnState &t:gTurnJobs) {t.~TurnState();new (&t) TurnState;}g=Published{};gContext=NativeAdrenoGpuContext{};gLog.clear();gContended=false;gWhileAsleep=nullptr;
    bringPath(*p);
    g.submit=&p->submit;g.clock=ringclock;g.lock=IOLockAlloc();g.wake_lock=IOLockAlloc();g.context=&gContext;g.published=true;
}
constexpr uint64_t kPicture=23166976;                      // of an IOSurface: 3040 x 1904 x 4 in whole 16 KiB pages
static IOMemoryDescriptor *surface(uint64_t bytes=kPicture)
{auto *d=new IOMemoryDescriptor;d->bytes=bytes;d->physical_base=fixture.next_physical;fixture.next_physical+=2*bytes+0x10000;++fixture.imports_live;return d;}
static int give(void *s,unsigned panel=0,uint32_t flags=0,uint64_t offset=0,uint64_t stride=12160)
{static const uint64_t panels[3]={0xfc800000,0xba000000,0xbc000000};const auto laid=rows(offset,stride);return baldur_gputurn_submit(0,s,&laid,3040,1904,90,panels[panel],7616,flags);}
static uint64_t *stamps() {return reinterpret_cast<uint64_t *>(static_cast<uint8_t *>(gTurnJobs[0].commands.mapping())+TurnState::TimesAt)+gTurnJobs[0].slot*8;}
static uint64_t gTicks=5000;
static void drawn() {stamps()[0]=gTicks;stamps()[1]=gTicks+=192;}                                    // the picture's commands ran to their end
static void retired() {fencemem[1]=gTurnJobs[0].fence;cp.regs[0x0806]=p->ring.writePointer();}           // the command processor has read all and written the fence
static void complete() {drawn();retired();}
static uint32_t translated(NativeAdrenoVm *vm,uint64_t iova,uint64_t out[5]) {return vm->occupant(iova,out);}

int main()
{
    uint32_t draw=0,all=0;
    {
        bring();
        IOMemoryDescriptor *s[3]={surface(),surface(),surface()};
        CHECK(baldur_gputurn_state(0,&draw,&all)==1 && baldur_gputurn_wait(0,1000)==1);
        const int first=give(s[0]);
        printf("  %s",gLog.c_str());
        if(first && gTurnJobs[0].space)printf("  poisoned %d, last operation %d, commands %d\n",gTurnJobs[0].space->vm()->poisoned(),int(gTurnJobs[0].space->vm()->lastResult().operation),gTurnJobs[0].commands.backed());
        CHECK(first==0);
        CHECK(gTurnJobs[0].fence && g.submit->outstanding()==1 && baldur_gputurn_state(0,&draw,&all)==0 && give(s[1])==1 && g.submit->outstanding()==1);
        uint64_t at[5];
        NativeAdrenoVm *vm=gTurnJobs[0].space->vm();
        CHECK(translated(vm,0x100000000,at) && at[1]==TurnState::CommandBytes && translated(vm,0x110000000,at) && at[1]==0x1615000 && translated(vm,0x140000000,at) && at[1]==kPicture);
        // The words in memory are those of GpuTurnPackets.h at these addresses.
        uint32_t want[baldur_gputurn::kWords];
        const uint32_t n=baldur_gputurn::build({0x140000000,0x110000000,12160,7616,3040,1904,90,uint64_t(0x100000000)+TurnState::TimesAt+gTurnJobs[0].slot*64},want);
        CHECK(n && !std::memcmp(static_cast<uint8_t *>(gTurnJobs[0].commands.mapping())+gTurnJobs[0].slot*4096,want,n*4));
        // The ring is told to run them, on the turn's own table.
        bool found=false;
        const uint32_t ib=uint32_t(gTurnJobs[0].commands_iova+gTurnJobs[0].slot*4096);
        for(unsigned i=0;i+3<8192;++i)found=found || (ringmem[i]==ib && ringmem[i+1]==1 && (ringmem[i+2]&0xfffff)==n);
        CHECK(found && p->ring.table()==vm->ttbr0());
        // Asked while it is drawn, asleep until it is done.
        gWhileAsleep=[] {static int naps;if(++naps==3)retired();};
        auto *times=reinterpret_cast<uint64_t *>(static_cast<uint8_t *>(gTurnJobs[0].commands.mapping())+TurnState::TimesAt)+gTurnJobs[0].slot*8;
        times[0]=1000;times[1]=1000+192*60;
        CHECK(baldur_gputurn_wait(0,12000)==1 && !g.waiters && baldur_gputurn_state(0,&draw,&all)==1 && draw==600 && all>=600);
        gWhileAsleep=nullptr;
        // 100 pictures: three surfaces, three buffers. Everything is mapped once.
        const unsigned segments=fixture.segment_calls;
        for(int i=0;i<100;++i) {const int r=give(s[i%3],unsigned(i)%3);if(r)printf("  picture %d: %d %s\n",i,r,gLog.c_str());CHECK(!r);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);}
        CHECK(fixture.segment_calls-segments<20000 && gTurnJobs[0].count==101);
        const unsigned after=fixture.segment_calls;
        for(int i=0;i<100;++i) {const int r=give(s[i%3],unsigned(i)%3);if(r)printf("  picture %d: %d, %zu outstanding, %s\n",i,r,g.submit->outstanding(),gLog.c_str());CHECK(!r);complete();}
        CHECK(fixture.segment_calls==after && g.submit->outstanding()<=2);
        // Surfaces come and go: never more than six are kept, and the ones given up are let go of.
        for(int i=0;i<40;++i) {
            IOMemoryDescriptor *one=surface();
            clock_us+=6000;
            CHECK(give(one,unsigned(i)%3)>=0);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);
            one->release();
            CHECK(fixture.imports_live<=3+6+3);
        }
        CHECK(!gTurnJobs[0].dead);
        // Not used for long: one is given up with every picture.
        clock_us+=30000000;
        for(int i=0;i<12;++i) {CHECK(give(s[0])==0);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);}
        unsigned held=0;
        for(auto &x:gTurnJobs[0].picture)held+=x.handle!=0;
        CHECK(held==1);
        puts("ok  a picture's way through the driver, 240 more, surfaces that come and go");

        // Not now.
        gContended=true;CHECK(give(s[0])==1);gContended=false;
        g.retire_in_flight=true;CHECK(give(s[0])==1);g.retire_in_flight=false;
        const unsigned live=fixture.imports_live;
        gContended=true;CHECK(give(s[1])==1 && fixture.imports_live==live && s[1]->retains==1 && !s[1]->wired);gContended=false;
        CHECK(give(s[0],0,0,32)==1 && give(s[0],0,0,0,12162)==1 && give(s[0],0,0,uint64_t(1)<<40)==1 && give(nullptr)==1);
        IOMemoryDescriptor *odd=surface(kPicture-4096*8);CHECK(give(odd)==1);
        CHECK(!gTurnJobs[0].dead && give(s[0])==0);
        // Not finished in time, then finished.
        CHECK(baldur_gputurn_wait(0,2000)==0 && !g.waiters && give(s[1])==1);
        complete();CHECK(baldur_gputurn_wait(0,2000)==1 && give(s[1])==0);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);
        puts("ok  a busy driver, layouts the engine cannot read, a picture that is late");
        const auto plain=rows(0,12160);CHECK(baldur_gputurn_submit(0,s[0],&plain,3040,1904,90,0xbe000000,7616,0)==-1 && give(s[0])==-1);
    }
    {   // Taken away: the driver has gone, or restarted the GPU.
        bring();
        IOMemoryDescriptor *s=surface();
        CHECK(give(s)==0);
        g.submit=new NativeAdrenoSubmit;                   // not attached: its ring says nothing any more
        CHECK(baldur_gputurn_wait(0,100)==0 && baldur_gputurn_state(0,nullptr,nullptr)==0 && give(s)==1);   // not yet, for ever: the processors turn
        bring();
        g.published=false;CHECK(give(s)==1);g.published=true;
        gContext.fail=kIOReturnNoResources;CHECK(give(s)==-1 && s->retains==2);   // the first scenario's import is still held
        CHECK(gLog.find("preparing failed")!=std::string::npos);
        bring();
        fixture.prepare_fail=true;CHECK(give(s)==-1);fixture.prepare_fail=false;
        bring();
        CHECK(!g.submit->setTableSwitching(1,[](void *,uint64_t){return IOReturn(kIOReturnSuccess);},nullptr) && give(s)==-1);
        bring();
        native_adreno_io_coherent=1;
        CHECK(give(s,1,1)==0 && gLog.find("caches asked")!=std::string::npos);
        native_adreno_io_coherent=0;
        puts("ok  a driver that is gone, not ready or out of memory");
    }
    {   // Restarted: some program's submission before the picture's hangs, the picture's is given to the ring again and drawn.
        auto restart=[](void *,NativeAdrenoRing *ring,uint32_t completed)->IOReturn {return ring->restart(completed);};
        bring();
        IOMemoryDescriptor *s=surface();
        for(int i=0;i<9;++i) {CHECK(give(s)==0);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);}      // every slot's stamp is known
        uint32_t other=0;
        const NativeAdrenoSubmitBuffer buffer={gTurnJobs[0].commands_handle,gTurnJobs[0].commands_iova,16};
        CHECK(!g.submit->submit(gTurnJobs[0].space->vm(),&buffer,1,7,&other,&g.clock,true,nullptr,0,nullptr));
        CHECK(give(s)==0 && gTurnJobs[0].fence==other+1);
        NativeAdrenoRecovery result{};
        CHECK(!g.submit->recover(restart,nullptr,&g.clock,&result) && result.fence==other && result.replayed==1 && g.submit->recoveryEpoch()==1);
        CHECK(baldur_gputurn_state(0,nullptr,nullptr)==0 && baldur_gputurn_wait(0,1000)==0 && give(s)==1);            // still to come, not lost
        complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1 && !gTurnJobs[0].dead);
        for(int i=0;i<9;++i) {CHECK(give(s)==0);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);}      // and it goes on
        // The picture's own hangs: its fence is reached without its stamp. Lost, and the next one is taken.
        CHECK(give(s)==0);const uint32_t mine=gTurnJobs[0].fence;
        CHECK(!g.submit->recover(restart,nullptr,&g.clock,&result) && result.fence==mine && result.guilty==gTurnJobs[0].space->vm());
        CHECK(baldur_gputurn_state(0,nullptr,nullptr)==-1 && !gTurnJobs[0].dead);
        CHECK(give(s)==0);complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);
        puts("ok  the GPU is restarted: another's hang, then its own");
    }
    {   // The monitor beside the panel: neither waits for the other's, and what one is told does not change the other.
        fixture.next_physical=0x200000000;                 // the bench's memory: clear of the panel's and the monitor's buffers, as the tablet's is
        bring();
        IOMemoryDescriptor *panel=surface(),*monitor[3]={surface(33177600),surface(33177600),surface(33177600)};
        auto copy=[&](int i) {static const uint64_t frames[2]={0xbe000000,0xc0000000};const auto laid=rows(0,15360);return baldur_gputurn_submit(1,monitor[i%3],&laid,3840,2160,0,frames[i%2],15360,0);};
        TurnState &m=gTurnJobs[1];
        const int one=copy(0),two=give(panel);
        if(one || two)printf("  the monitor %d, the panel %d: %s\n",one,two,gLog.c_str());
        CHECK(!one && !two && m.fence+1==gTurnJobs[0].fence && g.submit->outstanding()==2);
        CHECK(baldur_gputurn_state(1,nullptr,nullptr)==0 && baldur_gputurn_state(0,nullptr,nullptr)==0 && copy(1)==1 && m.space!=gTurnJobs[0].space);
        uint32_t want[baldur_gputurn::kWords];
        const uint32_t n=baldur_gputurn::build({0x140000000,0x110000000,15360,15360,3840,2160,0,uint64_t(0x100000000)+TurnState::TimesAt+m.slot*64},want);
        CHECK(n && !std::memcmp(static_cast<uint8_t *>(m.commands.mapping())+m.slot*4096,want,n*4));
        auto stamp=[](TurnState &t) {auto *w=reinterpret_cast<uint64_t *>(static_cast<uint8_t *>(t.commands.mapping())+TurnState::TimesAt)+t.slot*8;w[0]=gTicks;w[1]=gTicks+=192;};
        stamp(m);fencemem[1]=m.fence;                      // the monitor's is done, the panel's not yet
        CHECK(baldur_gputurn_state(1,nullptr,nullptr)==1 && baldur_gputurn_state(0,nullptr,nullptr)==0 && !baldur_gputurn_forget(0));
        complete();CHECK(baldur_gputurn_state(0,nullptr,nullptr)==1);
        auto both=[&](int i) {CHECK(copy(i)==0 && give(panel,unsigned(i)%3)==0);stamp(m);complete();CHECK(baldur_gputurn_state(1,nullptr,nullptr)==1 && baldur_gputurn_state(0,nullptr,nullptr)==1);};
        for(int i=0;i<200;++i)both(i);
        baldur_gputurn_paused=1;CHECK(give(panel)==1 && copy(0)==0);stamp(m);fencemem[1]=m.fence;cp.regs[0x0806]=p->ring.writePointer();
        CHECK(baldur_gputurn_state(1,nullptr,nullptr)==1);baldur_gputurn_paused=0;
        // Unplugged: macOS gets its three pictures back, the panel keeps its one. Plugged in again it goes on.
        const unsigned live=fixture.imports_live;
        CHECK(monitor[0]->retains==2 && monitor[2]->retains==2);
        gContended=true;CHECK(!baldur_gputurn_forget(1));gContended=false;
        for(int i=0;i<4 && !baldur_gputurn_forget(1);++i)(void)g.submit->retireCompleted();
        CHECK(baldur_gputurn_forget(1) && baldur_gputurn_forget(9) && fixture.imports_live==live && panel->retains==2);
        for(auto *d:monitor)CHECK(d->retains==1 && !d->wired);
        for(int i=0;i<20;++i)both(i);
        // The monitor's job off does not take the panel's with it.
        const auto wide=rows(0,15360),high=rows(0,12160);
        CHECK(baldur_gputurn_submit(1,monitor[0],&wide,3840,2160,0,0xc4000000,15360,0)==0);stamp(m);fencemem[1]=m.fence;cp.regs[0x0806]=p->ring.writePointer();
        CHECK(baldur_gputurn_submit(1,monitor[0],&wide,3840,2160,0,0xc8000000,15360,0)==-1 && copy(0)==-1 && give(panel)==0);complete();
        CHECK(gLog.find("off for the monitor")!=std::string::npos && baldur_gputurn_submit(2,panel,&high,3040,1904,90,0xba000000,7616,0)==-1);
        puts("ok  the monitor's pictures beside the panel's, unplugged and plugged in again");
    }
    {   // Compressed pictures: the monitor's copied and the panel's turned straight away, others unpacked for the processors.
        fixture.next_physical=0x200000000;
        bring();
        constexpr uint64_t k4K=33554432,k5K=59244544,kPanelSize=23658496;      // what macOS allocates
        baldur_packed::Picture on4K,on5K,onPanel;
        CHECK(baldur_packed::find(baldur_packed::kBgra,3840,2160,k4K,on4K) && on4K.compressed && baldur_packed::find(baldur_packed::kBgra,5120,2880,k5K,on5K) &&
            on5K.compressed && baldur_packed::find(baldur_packed::kBgra,3040,1904,kPanelSize,onPanel) && onPanel.compressed);
        IOMemoryDescriptor *big=surface(k4K),*bigger=surface(k5K),*panel=surface(kPanelSize),*small=surface(k4K-4096*64);
        TurnState &m=gTurnJobs[1],&own=gTurnJobs[0];
        auto told=[](TurnState &t,const baldur_gputurn::Blit &b) {
            uint32_t want[baldur_gputurn::kWords];
            const uint32_t n=baldur_gputurn::build(b,want);
            return n && !std::memcmp(static_cast<uint8_t *>(t.commands.mapping())+t.slot*4096,want,n*4);
        };
        auto times=[](TurnState &t) {return uint64_t(0x100000000)+TurnState::TimesAt+t.slot*64;};
        CHECK(baldur_gputurn_submit(1,big,&on4K,3840,2160,0,0xbe000000,15360,0)==0);
        CHECK(told(m,{0x140000000+139264,0x110000000,15360,15360,3840,2160,0,times(m),0x140000000,0x88004}));
        CHECK(gLog.find("first compressed picture")!=std::string::npos && baldur_gputurn_submit(1,big,&on4K,3840,2160,0,0xbe000000,15360,0)==1);
        auto finish=[](TurnState &t) {auto *w=reinterpret_cast<uint64_t *>(static_cast<uint8_t *>(t.commands.mapping())+TurnState::TimesAt)+t.slot*8;w[0]=gTicks;w[1]=gTicks+=192;
            fencemem[1]=t.fence;cp.regs[0x0806]=p->ring.writePointer();};
        finish(m);CHECK(baldur_gputurn_state(1,nullptr,nullptr)==1);
        CHECK(baldur_gputurn_submit(0,panel,&onPanel,3040,1904,270,0xba000000,7616,0)==0);
        CHECK(told(own,{0x140000000+94208,0x110000000,12288,7616,3040,1904,270,times(own),0x140000000,0x5c003}));finish(own);
        CHECK(baldur_gputurn_submit(1,small,&on4K,3840,2160,0,0xbe000000,15360,0)==1 && !m.dead);          // the flags fit, the tiles do not
        // Unpacked: rows of memory that is kept for the next one, made anew only for a larger picture, asleep meanwhile.
        static TurnState *busy;busy=&m;
        static decltype(finish) *end;end=&finish;
        gWhileAsleep=[] {(*end)(*busy);};
        uint32_t stride=0;
        const unsigned live=fixture.imports_live;
        const void *const at=baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride);
        CHECK(at && stride==15360 && at==m.plain.backing.mapping() && m.plain.bytes==33177600 && fixture.imports_live==live);
        CHECK(told(m,{0x140000000+139264,kTurnPlain,15360,15360,3840,2160,0,times(m),0x140000000,0x88004}));
        for(int i=0;i<20;++i)CHECK(baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride)==at);
        const void *const larger=baldur_gputurn_plain(1,bigger,&on5K,5120,2880,&stride);
        CHECK(larger && stride==20480 && m.plain.bytes==58982400 && baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride)==larger && stride==15360);
        CHECK(!baldur_gputurn_plain(1,big,nullptr,3840,2160,&stride) && !baldur_gputurn_plain(9,big,&on4K,3840,2160,&stride));
        const auto flat=rows(0,15360);CHECK(!baldur_gputurn_plain(1,big,&flat,3840,2160,&stride));                // the processors read that themselves
        baldur_gputurn_paused=1;busy=&own;CHECK(baldur_gputurn_plain(0,panel,&onPanel,3040,1904,&stride) && stride==12288-0*1);baldur_gputurn_paused=0;busy=&m;
        // Not wanted any more: given back.
        clock_us+=30000000;
        CHECK(m.plain.handle && baldur_gputurn_submit(1,big,&on4K,3840,2160,0,0xbe000000,15360,0)==0);finish(m);
        CHECK(!m.plain.handle && !m.plain.backing.backed() && baldur_gputurn_state(1,nullptr,nullptr)==1);
        CHECK(baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && m.plain.handle);
        for(int i=0;i<4 && !baldur_gputurn_forget(1);++i)(void)g.submit->retireCompleted();
        CHECK(baldur_gputurn_forget(1) && !m.plain.handle && big->retains==1 && bigger->retains==1);
        puts("ok  compressed pictures: copied, turned, unpacked for the processors");
        // One is lost: once more. Two: given up. Never done: given up in time for macOS, and nothing is given while it may still write.
        static int losses;
        gWhileAsleep=[] {
            if(losses-->0) {
                auto restart=[](void *,NativeAdrenoRing *ring,uint32_t completed)->IOReturn {return ring->restart(completed);};
                NativeAdrenoRecovery result{};
                CHECK(!g.submit->recover(restart,nullptr,&g.clock,&result) && result.fence==busy->fence);
            } else (*end)(*busy);
        };
        losses=1;CHECK(baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride));
        losses=2;CHECK(!baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && !m.dead && turnSpent(m));
        // Three hangs within a minute: its address space is given up. Ten seconds later it gets another, with nothing of the old one left.
        CHECK(!baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && m.dead);
        clock_us+=9000000;CHECK(!baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && m.dead);
        const auto *const spent=m.space;const unsigned before=fixture.imports_live;
        clock_us+=1100000;
        CHECK(baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && !m.dead && !turnSpent(m) && fixture.imports_live<=before && gContext.destroyed==1);
        (void)spent;
        CHECK(baldur_gputurn_submit(1,big,&on4K,3840,2160,0,0xbe000000,15360,0)==0);finish(m);CHECK(baldur_gputurn_state(1,nullptr,nullptr)==1);
        gWhileAsleep=nullptr;
        const uint64_t began=clock_us;
        const uint32_t count=m.count;
        CHECK(!baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && clock_us-began>=4000000 && clock_us-began<4100000 && m.count==count+1);
        CHECK(!baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && m.count==count+1);
        finish(m);
        // Somebody else holds the driver: asked again and again, for the same time.
        gContended=true;const uint64_t from=clock_us;CHECK(!baldur_gputurn_plain(1,big,&on4K,3840,2160,&stride) && clock_us-from>=3900000 && clock_us-from<4300000);gContended=false;
        // A failure is not for ever for a picture nobody else can read; for others it is, as before.
        gWhileAsleep=[] {(*end)(*busy);};
        fixture.prepare_fail=true;
        IOMemoryDescriptor *next=surface(k4K);
        CHECK(!baldur_gputurn_plain(1,next,&on4K,3840,2160,&stride) && m.dead);
        fixture.prepare_fail=false;
        CHECK(!baldur_gputurn_plain(1,next,&on4K,3840,2160,&stride));
        clock_us+=1100000;
        CHECK(baldur_gputurn_submit(1,next,&flat,3840,2160,0,0xbe000000,15360,0)==-1 && m.dead);
        CHECK(baldur_gputurn_plain(1,next,&on4K,3840,2160,&stride) && !m.dead);
        puts("ok  compressed pictures that are lost, late, or fail for a while");
    }
    puts("ok");
}

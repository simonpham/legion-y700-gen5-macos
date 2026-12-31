// SPDX-License-Identifier: BSD-2-Clause-Patent
// The hang rule inside the driver: NativeAdrenoSubmit.cpp as the kernel's build makes it (scripts/baldur_adreno_submit.py) on this board's ring
// (driver_bench.h). Built and run by driver.sh.
#include "driver_bench.h"
#include "../BaldurGpuHang.h"

extern "C" {extern volatile uint32_t baldur_gpu_hang_rule;extern void (*native_adreno_board_counts)(bgh_counts *out);}
extern "C" bool baldur_gpu_hang_ask(uint64_t now_us);
constexpr uint32_t Works=0x00ec2405,Rests=0x00000005;      // the status at the hang of m3-log14; the command processor alone
static unsigned times(const char *text) {unsigned n=0;for(size_t at=0;(at=gLog.find(text,at))!=std::string::npos;++at)++n;return n;}
static bool logged(const char *text) {return times(text)!=0;}

struct Program {                                           // a process: an address space, and a buffer with its command list
    NativeAdrenoProcessVm *space=nullptr;NativeAdrenoMemory lists;uint64_t handle=0;int pid;
    static constexpr uint64_t At=0x100040000;
    static constexpr uint32_t Second=0x2000;               // the list that the first one calls, at this byte
    Program(NativeAdrenoGpuContext &context,int id):pid(id)
    {
        CHECK(!context.createVm(&space) && !lists.allocate(16384,40,false,16384) && !space->vm()->map(&lists,0,At,3,0,2,&handle));
        auto *w=static_cast<volatile uint32_t *>(lists.mapping());
        for(uint32_t i=0;i<4096;++i)w[i]=0xc0de0000u+i;    // every word says where it is
        w[600]=0x70bf8003;w[601]=uint32_t(At+Second);w[602]=uint32_t((At+Second)>>32);w[603]=700;
    }
};
struct Bench {
    Path path;NativeAdrenoGpuContext context;Program page,other;
    Bench():path(),context(),page((bringPath(path),context),1507),other(context,178) {gLog.clear();clock_us=1000000;}
    uint32_t give(Program &who,uint64_t queue)
    {
        const NativeAdrenoSubmitBuffer list={who.handle,Program::At,2566*4};
        uint32_t fence=0;path.submit.nextOwner(who.pid);
        CHECK(!path.submit.submit(who.space->vm(),&list,1,queue,&fence,&ringclock,false,nullptr,0,nullptr));
        return fence;
    }
    void stands(uint32_t status)                           // in the second list, whose words the CP has read up to 40 before the end
    {
        cp.regs[0x12]=status;cp.regs[0x900]=uint32_t(Program::At);cp.regs[0x901]=1;cp.regs[0x902]=1900;cp.regs[0x919]=62u<<16;
        cp.regs[0x904]=uint32_t(Program::At+Program::Second);cp.regs[0x905]=1;cp.regs[0x906]=0;cp.regs[0x91a]=40u<<16;
    }
    void done(uint32_t fence) {fencemem[1]=fence;cp.regs[0x0806]=path.ring.writePointer();}
    unsigned untilHang(unsigned most=30000)                // ms until the check, every 500 ms, calls it a hang; 0: it does not
    {
        for(unsigned ms=500;ms<=most;ms+=500) {
            bool hung=false;clock_us+=500000;
            CHECK(!path.submit.hangCheck(&hung));
            if(hung)return ms;
        }
        return 0;
    }
    NativeAdrenoRecovery recover()
    {
        NativeAdrenoRecovery result{};
        CHECK(!path.submit.recover([](void *,NativeAdrenoRing *ring,uint32_t completed)->IOReturn {return ring->restart(completed);},nullptr,&ringclock,&result));
        return result;
    }
    IOReturn wait(uint32_t fence) {return path.submit.wait(fence,&ringclock,1000);}
};

int main()
{
    {   // The old rule: a job that only shades is taken for a hang after a second or so, however busy the GPU is. That is what met Chrome.
        Bench b;baldur_gpu_hang_rule=0;
        const uint32_t slow=b.give(b.page,71);b.stands(Works);
        const unsigned ms=b.untilHang();
        CHECK(ms>=500 && ms<=2000 && slow==1);
        puts("ok  rule 0: a long job is a hang");
    }
    {   // The new rule: 4 s of work are no hang, and the log says that the old rule would have stopped it.
        Bench b;baldur_gpu_hang_rule=2;
        const uint32_t slow=b.give(b.page,71);b.stands(Works);
        CHECK(!b.untilHang(4000));
        b.done(slow);const uint32_t next=b.give(b.page,71);
        CHECK(!b.untilHang(500) && b.wait(slow)==kIOReturnSuccess && next==slow+1);
        CHECK(times("finished after more than")==1 && logged("the old rule would have restarted") && !logged(" hangs: "));
        puts("ok  rule 2: a long job may finish");
    }
    {   // Every finished job's time is counted for the program that gave it. Without stamps, as we start it: by the driver's clock.
        Bench b;baldur_gpu_hang_rule=0;gUse.clear();
        const uint32_t one=b.give(b.page,71),two=b.give(b.other,5);
        clock_us+=30000;b.done(one);CHECK(b.wait(one)==kIOReturnSuccess);
        clock_us+=2000;b.done(two);CHECK(b.wait(two)==kIOReturnSuccess);
        CHECK(gUse[1507]==std::make_pair(1u,uint64_t(30000)) && gUse[178]==std::make_pair(1u,uint64_t(2000)));
    }
    {   // With the GPU's stamps (19.2 MHz) exactly, also when both are found finished at once.
        Bench b;baldur_gpu_hang_rule=0;gUse.clear();b.path.ring.setTimeline(true);
        const uint32_t one=b.give(b.page,71),two=b.give(b.other,5);
        const auto stamp=[](uint32_t fence,uint64_t start,uint64_t end) {std::memcpy(&fencemem[(512+(fence&63)*16)/4],&start,8);std::memcpy(&fencemem[(520+(fence&63)*16)/4],&end,8);};
        stamp(one,1920000,1920000+19200*700);stamp(two,1920000+19200*700,1920000+19200*702);
        clock_us+=800000;b.done(two);
        CHECK(b.wait(one)==kIOReturnSuccess && b.wait(two)==kIOReturnSuccess);
        CHECK(gUse[1507]==std::make_pair(1u,uint64_t(700000)) && gUse[178]==std::make_pair(1u,uint64_t(2000)));
        // Metal is told each one's own begin and end, in the processor's time, and nobody another program's.
        uint64_t b1=0,e1=0,b2=0,e2=0;
        CHECK(gTimes.read(one,one,1507,&b1,&e1) && gTimes.read(two,two,178,&b2,&e2) && !gTimes.read(two,two,1507,&b1,&e1));
        const auto about=[](uint64_t is,uint64_t ns) {return is+60>ns && is<ns+60;};       // a tick is 52 ns
        CHECK(about(e1-b1,700000000) && about(e2-b2,2000000) && e1<=(clock_us+1)*1000 && e2<=(clock_us+1)*1000);
        // The end is written by the event that waits for the work: RB_DONE_TS with the always-on counter as its source, as Mesa does it.
        unsigned ends=0;
        for(unsigned i=0;i+3<sizeof ringmem/4;++i)ends+=ringmem[i]==0x70468003u && ringmem[i+1]==(0x16u|3u<<20|1u<<27);
        CHECK(ends==2);
        puts("ok  time by program");
    }
    {   // Endless work is a hang after 10 s. The log says whose it was and shows its commands up to the place where it stands.
        Bench b;baldur_gpu_hang_rule=2;
        const uint32_t mine=b.give(b.page,71),window=b.give(b.page,72),again=b.give(b.page,71),theirs=b.give(b.other,5);
        b.stands(Works);
        const unsigned ms=b.untilHang();
        CHECK(ms>=10000 && ms<=11000 && logged("it has worked too long"));
        CHECK(logged("is of process 1507 (program 1507), queue 0x47, 1 command lists"));
        CHECK(logged("ib1 0x100040000 of 2566 words, stands at 604") && logged("ib2 0x100042000 of 700 words, stands at 660"));
        CHECK(logged("ib1 +344: c0de0158") && logged("ib1 +600: 70bf8003 00042000 00000001 000002bc") && logged("ib2 +656: c0de0a90"));
        CHECK(!logged("ib2 +680:"));                       // 16 words beyond it, no more
        // Only the queue that hung loses its waiting work: the program's other queue and everybody else go on.
        const NativeAdrenoRecovery r=b.recover();
        CHECK(r.fence==mine && r.guilty==b.page.space->vm() && r.replayed==3 && logged("and 1 more of its queue"));
        CHECK(b.wait(mine)==kIOReturnAborted && b.wait(again)==kIOReturnAborted);
        b.done(theirs);
        CHECK(b.wait(window)==kIOReturnSuccess && b.wait(theirs)==kIOReturnSuccess);
        CHECK(baldur_gpu_hang_ask(clock_us) && !baldur_gpu_hang_ask(clock_us+61000000));    // for a minute nobody trusts the status page alone
        puts("ok  rule 2: endless work, who it was, and who goes on");
    }
    {   // A program's own memory has no mapping in the kernel, as on the tablet (m3-log16: "ib1 cannot be read"): the board's reader has the words.
        Bench b;baldur_gpu_hang_rule=0;
        static NativeAdrenoMemory own;static uint64_t handle;
        constexpr uint64_t At=0x100080000;
        CHECK(!own.allocateSystem(16384,40,16384,true) && !own.mapping() && !b.page.space->vm()->map(&own,0,At,3,0,2,&handle));
        native_adreno_cached_read32=[](uint64_t physical,uint32_t *value) -> int {
            for(size_t j=0;j<own.spanCount();++j) {
                const auto &span=own.spans()[j];
                if(physical-span.physical<span.bytes) {*value=0xbeef0000u+uint32_t((span.offset+physical-span.physical)/4);return 0;}
            }
            return 1;
        };
        const NativeAdrenoSubmitBuffer list={handle,At,2566*4};
        uint32_t fence=0;b.path.submit.nextOwner(b.page.pid);
        CHECK(!b.path.submit.submit(b.page.space->vm(),&list,1,71,&fence,&ringclock,false,nullptr,0,nullptr));
        b.stands(Works);cp.regs[0x900]=uint32_t(At);
        CHECK(b.untilHang() && logged("ib1 0x100080000 of 2566 words, stands at 604") && !logged("cannot be read"));
        CHECK(logged("ib1 +344: beef0158 beef0159") && logged("ib1 +600: beef0258"));
        native_adreno_cached_read32=nullptr;
        puts("ok  the commands of a program whose memory the kernel has not mapped");
    }
    {   // Nothing works any more: found within a second, as before.
        Bench b;baldur_gpu_hang_rule=2;
        b.give(b.page,71);b.stands(Rests);
        CHECK(b.untilHang()<=1000 && logged("nothing works any more"));
        puts("ok  rule 2: a stopped GPU is found at once");
    }
    {   // A program without queue names loses the one job only; so does everybody under the old rule.
        Bench b;baldur_gpu_hang_rule=2;
        const uint32_t mine=b.give(b.page,0),next=b.give(b.page,0);b.stands(Rests);
        CHECK(b.untilHang() && b.recover().fence==mine);b.done(next);
        CHECK(b.wait(mine)==kIOReturnAborted && b.wait(next)==kIOReturnSuccess);
        Bench c;baldur_gpu_hang_rule=0;
        const uint32_t first=c.give(c.page,71),second=c.give(c.page,71);c.stands(Rests);
        CHECK(c.untilHang() && c.recover().fence==first);c.done(second);
        CHECK(c.wait(first)==kIOReturnAborted && c.wait(second)==kIOReturnSuccess);
        puts("ok  one job lost, the next one kept");
    }
    {   // The chip's counters: rule 2 only writes down what they did, rule 3 believes them. More runs in it from look to look, or not.
        static bool runs;static uint64_t ran;
        native_adreno_board_counts=[](bgh_counts *out) {*out={};out->at[2]=ran+=runs?1000:0;};
        for(uint32_t rule=2;rule<=3;++rule) {
            Bench b;baldur_gpu_hang_rule=rule;runs=true;
            const uint32_t slow=b.give(b.page,71);b.stands(Works);
            CHECK(!b.untilHang(9000));                     // a long shader may go on by both
            b.done(slow);b.give(b.page,71);CHECK(!b.untilHang(500));
            CHECK(logged("the old rule would have restarted the GPU; its counters ran in 17 of 17 looks: compute 17000; the chip's own detector is silent"));
            runs=false;gLog.clear();
            const uint32_t again=b.give(b.page,71),window=b.give(b.page,72);
            const unsigned ms=b.untilHang();               // the job after the slow one was looked at once, 500 ms ago
            CHECK(rule==2?ms>=9500 && ms<=10500:ms==2000);
            CHECK(rule==2?logged("it has worked too long"):logged("it says that it works, and nothing runs in it"));
            CHECK(logged("its counters stood still in all of ") && logged("; rule 3 says hung after 2000 ms;"));
            CHECK(b.recover().fence==slow+1 && b.wait(again)==kIOReturnAborted);     // its queue goes with it, by both
            b.done(window);CHECK(b.wait(window)==kIOReturnSuccess);
        }
        // They cannot be read: rule 3 is rule 2.
        native_adreno_board_counts=[](bgh_counts *out) {*out={};out->unread="the core has no power";};
        Bench b;baldur_gpu_hang_rule=3;b.give(b.page,71);b.stands(Works);
        CHECK(b.untilHang()>=10000 && logged("its counters say nothing (the core has no power)"));
        native_adreno_board_counts=nullptr;
        puts("ok  rule 3: a chip in which nothing runs");
    }
    puts("ok");
}

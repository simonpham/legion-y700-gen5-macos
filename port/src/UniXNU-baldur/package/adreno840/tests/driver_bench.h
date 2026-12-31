// SPDX-License-Identifier: MIT
// For tests over the driver's own sources: upstream's software SMMU and command processor (drivers/Adreno740/tests/test_submit.cpp, whose scaffolding
// is taken over here), address spaces of 36 bits as programs get them, and table switching by the command processor. See driver.sh.
#pragma once
#include "XnuMemoryFixture.h"
#include <cstdarg>
#include <map>
#include <string>
#define main upstream_main
#include "test_submit.cpp"
#undef main
#include "NativeAdrenoSmmuMemory.h"
#include "NativeAdrenoPool.h"
#include "JobTimes.h"

std::string gLog;                                         // what the driver wrote with IOLog (driver_fixture.py)
void testLog(const char *format,...) {char line[400];va_list a;va_start(a,format);vsnprintf(line,sizeof line,format,a);va_end(a);gLog+=line;}
std::map<int,std::pair<unsigned,uint64_t>> gUse;          // jobs and us by process, as the driver reports them to GpuUse.cpp
extern "C" void baldur_gpu_use_note(int32_t pid,uint64_t us) {++gUse[pid].first;gUse[pid].second+=us;}
static baldur_job_times::Table gTimes;
extern "C" void baldur_job_times_note(uint32_t fence,int32_t pid,uint32_t status,uint64_t begin,uint64_t end,uint64_t given_us,uint64_t seen_us,uint64_t took_us)
{if(status&2)gTimes.note(fence,pid,status==31,begin,end,given_us,seen_us,took_us);}      // JobTimes.cpp's
static std::map<uint32_t,int32_t> gInLine;                  // JobOrder.h's view: the jobs given and not yet taken, by fence
extern "C" void baldur_job_given(uint32_t fence,int32_t pid,uint32_t,uint64_t) {gInLine[fence]=pid;}
extern "C" void baldur_job_took(uint32_t fence,int32_t pid,uint32_t,uint64_t us,uint64_t all_us,uint64_t,bool) {CHECK(gInLine.count(fence) && gInLine[fence]==pid && all_us>=us);gInLine.erase(fence);}
extern "C" void proc_name(int pid,char *name,int bytes) {snprintf(name,size_t(bytes),"program %d",pid);}

struct NativeAdrenoProcessVm {
    NativeAdrenoTablePages tables;ArmSmmu4KLiveArena arena{};ArmSmmu4KLiveState state{};ArmSmmu4KLiveVisibility visibility{};ArmSmmu4KContextConfig config{};
    NativeAdrenoVm own;
    NativeAdrenoVm *vm() {return &own;}
};
constexpr unsigned kBits=36;
static ArmSmmu4KContextConfig gConfig;

struct NativeAdrenoGpuContext {
    unsigned made=0;IOReturn fail=0;
    IOReturn createVm(NativeAdrenoProcessVm **out)       // NativeAdrenoGpuContext.cpp's, without the ring's own buffers
    {
        *out=nullptr;if(fail)return fail;
        auto *p=new NativeAdrenoProcessVm;
        const uint64_t aperture=UINT64_C(1)<<kBits;
        IOReturn status=NativeAdrenoPrepareSmmuMemory(&p->tables,kBits,40,0,aperture,0,size_t(aperture/4096),&p->arena,&p->state,&p->visibility);
        if(status) {printf("  address space: tables %d\n",status);return status;}
        p->config=gConfig;p->config.lower=&p->arena.config;p->config.lower_tables=&p->state.tables;p->config.asid=16+made;p->config.ttbr0_switched=1;
        p->state.detached=1;p->state.context_offset=CB;
        NativeAdrenoVmRegion lower={&p->tables,&p->arena,&p->state};
        p->own.keepStreamsOnFailure();
        status=p->own.attach(&smmuio,&p->config,&streams,&lower,nullptr,1048576,262144);
        if(status)printf("  address space: attach %d, operation %d\n",status,int(p->own.lastResult().operation));
        if(!status) {++made;*out=p;}
        return status;
    }
    unsigned destroyed=0;
    IOReturn destroyVm(NativeAdrenoProcessVm *p)         // the same one's: refuses while anything is still mapped in it
    {
        IOReturn status=p->own.invalidateAsid();
        if(!status)status=p->own.detach();
        if(!status)status=p->tables.release();
        if(!status) {delete p;++destroyed;}
        return status;
    }
};

static void bringPath(Path &p)                             // exposed() of test_submit.cpp with these address spaces
{
    smmuReset();cp=CpPeer{};clock_us=1000;
    std::memset(ringmem,0xef,sizeof(ringmem));std::memset(fencemem,0,sizeof(fencemem));
    CHECK(!NativeAdrenoPrepareSmmuMemory(&p.tables,kBits,40,0x800000,65536,0,16,&p.arena,&p.state,&p.visibility));
    context=(ArmSmmu4KContextConfig){.lower=&p.arena.config,.lower_tables=&p.state.tables,.id0=mmio[0x20/4],.id2=mmio[0x28/4],.asid=1,.coherent_walk=1,
        .stall_on_fault=0,.continue_after_fault=1};
    context.ttbr0_switched=1;
    ArmSmmu4KContextConfig actual=context;
    CHECK(ArmSmmu4KEncodeContext(&actual,&context_image)==ArmSmmu4KSuccess);
    mmio[0x1008/4]=context_image.cbar;mmio[0x1808/4]=context_image.cba2r;
    mmio[CB/4]=context_image.sctlr;mmio[(CB+0x10)/4]=context_image.tcr2;mmio[(CB+0x30)/4]=context_image.tcr;
    std::memcpy(mmio+(CB+0x20)/4,&context_image.ttbr0,8);std::memcpy(mmio+(CB+0x28)/4,&context_image.ttbr1,8);
    mmio[(CB+0x38)/4]=context_image.mair0;
    CHECK(!ArmSmmu4KAttachStreams(&smmuio,&streams,routes,2,2,&context,&route_result));
    NativeAdrenoVmRegion lower={&p.tables,&p.arena,&p.state};
    CHECK(!p.vm.attach(&smmuio,&context,&streams,&lower,nullptr,32,1000));
    CHECK(!p.ring.attach(&ringio,&ringcache,ringmem,sizeof(ringmem),0x100000,fencemem,sizeof(fencemem),0x108000) && !p.submit.attach(&p.vm,&p.ring));
    CHECK(!p.submit.setTableSwitching(2,[](void *,uint64_t){return IOReturn(kIOReturnSuccess);},nullptr));
    gConfig=context;
}

/* SPDX-License-Identifier: MIT */
/* baldur: the GPU brings a part of one surface into a part of another, at another size if need be, for displays that only exist in memory
 * (BaldurMirror.inc). Beside the panel's and the monitor's jobs of BaldurGpuTurn.inc, which this is included after and whose pieces it uses, in an
 * address space of its own.
 *
 * Unlike those, several copies may be in the GPU's line at once: whoever asked goes on as soon as its copy is there, and everything that wants the
 * target's pixels afterwards stands behind it in the same line or asks IOSurface, which waits (BaldurSurfaceWrites.inc). Another difference: the target is
 * a surface that others use as well, so both pictures go through the processors' caches as a program's do: cleaned before the GPU looks, and the
 * target's thrown away when the copy is over. The GPU does not look into those caches itself: on this tablet it must not when it writes. */
#include "MirrorRequest.h"

namespace {
struct CopyState {
    enum : unsigned {Sources=6,Targets=8,Slots=8,SlotBytes=4096,TimesAt=Slots*SlotBytes,CommandBytes=TimesAt+4096};
    struct Slot {
        uint32_t fence=0,epoch=0;
        uint64_t ended=0;                    /* what the slot's second stamp said before */
        bool asked=false;                    /* somebody still wants to know how it ended */
    };
    NativeAdrenoProcessVm *space=nullptr;
    NativeAdrenoMemory commands;
    uint64_t commands_handle=0,commands_iova=0;
    TurnPages from[Sources],to[Targets];
    Slot slot[Slots];
    bool dead=false;
    unsigned deaths=0;
    uint64_t again_us=0;
    uint32_t count=0;
    template<class Each> void pages(Each each) {for(TurnPages &p:from)each(p);for(TurnPages &p:to)each(p);}
};
struct CopyTicket {uint32_t slot=0,fence=0;};
constinit CopyState gCopies;
IOLock *gCopyLock=nullptr;                                 /* gCopies. Taken before g.lock, and by nobody who holds that */
constexpr uint64_t kCopyFrom=kTurnCommands+kTurnStep,kCopyTo=kCopyFrom+CopyState::Sources*kTurnStep;
constexpr uint32_t kCopyBusyUs=100000;

/* Calls what under the driver's lock while nobody retires jobs. Busy is over in a moment: again, but not for ever. */
template<class What> IOReturn copyUnder(What what)
{
    const uint64_t began=turnNow();
    for(;;) {
        IOLockLock(g.lock);
        bool free=!g.retire_in_flight;
        if(!free) {
            uint64_t deadline=0;
            clock_interval_to_deadline(kTurnRetireUs,NSEC_PER_USEC,&deadline);
            free=waitRetireIdleLockedDeadline(deadline);
        }
        const IOReturn status=free?what():kIOReturnBusy;
        IOLockUnlock(g.lock);
        if(status!=kIOReturnBusy || turnNow()-began>=kCopyBusyUs)return status;
        IOSleep(1);
    }
}
bool copyOver(uint32_t fence,uint32_t *epoch)
{
    uint32_t done[2]={0,0};
    return g.submit && g.submit->hwRingDoneLockFree(done,epoch) && int32_t(done[0]-fence)>=0;
}
volatile uint64_t *copyStamps(CopyState &t,uint32_t slot)
{
    uint8_t *const at=static_cast<uint8_t *>(t.commands.mapping())+CopyState::TimesAt;
    (void)NativeAdrenoMaintainOwnedPages(at,4096,NativeAdrenoInvalidate);       /* the processor has only ever read these lines */
    return reinterpret_cast<volatile uint64_t *>(at)+slot*8;
}
IOReturn copyOff(CopyState &t,const char *what,IOReturn status)
{
    if(t.deaths++<8)IOLog("BALDUR GpuCopy: %s failed (%#x), nothing is copied for a while\n",what,unsigned(status));
    t.dead=true;t.again_us=turnNow()+(turnSpent(t)?kTurnAfterHangsUs:kTurnAgainUs);
    return status;
}
TurnPages *copyKnown(TurnPages *pages,unsigned count,const void *key,uint64_t bytes)
{
    for(unsigned i=0;i<count;++i)if(pages[i].handle && pages[i].key==key && pages[i].bytes==bytes)return &pages[i];
    return nullptr;
}
/* Under both locks: pages[], the one used longest ago or not at all, maps memory instead. */
IOReturn copyMap(NativeAdrenoVm *vm,TurnPages *pages,unsigned count,uint64_t base,NativeAdrenoPreparedImport *made,void *memory,unsigned permissions,TurnPages **out)
{
    TurnPages *p=pages;
    for(unsigned i=1;i<count && p->handle;++i)if(!pages[i].handle || pages[i].used_us<p->used_us)p=&pages[i];
    IOReturn status=turnUnmap(vm,p);
    if(!status)status=turnMap(vm,p,base+uint64_t(p-pages)*kTurnStep,made,memory,0,permissions,false);
    if(!status)*out=p;
    return status;
}

/* Under gCopyLock. asked: the copy with distances from the surfaces' first bytes (MirrorRequest.h). Busy: no room in the line now, ask again after a
 * copy has ended. Success: it is in the GPU's line, and copyEnd() has to be asked with the ticket. */
IOReturn copyGive(const baldur_gputurn::Copy &asked,IOMemoryDescriptor *from_memory,IOMemoryDescriptor *to_memory,CopyTicket *ticket)
{
    CopyState &t=gCopies;
    if(!__atomic_load_n(&g.published,__ATOMIC_ACQUIRE) || !g.submit || !g.lock || !g.clock.now_us)return kIOReturnNotReady;
    if(t.dead) {
        if(turnNow()<t.again_us)return kIOReturnAborted;
        t.dead=false;
    } else if(turnSpent(t))return copyOff(t,"the third copy within a minute",kIOReturnAborted);
    const uint64_t from_bytes=from_memory?from_memory->getLength():0,to_bytes=to_memory?to_memory->getLength():0;
    if(!to_bytes || ((from_bytes|to_bytes)&4095) || from_bytes>kTurnStep || to_bytes>kTurnStep || (!asked.fill && !from_bytes))return kIOReturnBadArgument;
    uint32_t slot=0,epoch=0;
    while(slot<CopyState::Slots && (t.slot[slot].asked || (t.slot[slot].fence && !copyOver(t.slot[slot].fence,&epoch))))++slot;
    if(slot==CopyState::Slots)return kIOReturnBusy;
    const char *what="preparing";
    IOReturn status=copyUnder([&] {return turnPrepare(t);});
    if(status==kIOReturnBusy)return status;
    /* Wiring and looking up the pages takes a while, so it is done without the driver's lock. */
    TurnPages *from=asked.fill?nullptr:copyKnown(t.from,CopyState::Sources,from_memory,from_bytes),*to=copyKnown(t.to,CopyState::Targets,to_memory,to_bytes);
    NativeAdrenoPreparedImport new_from{},new_to{};
    if(!status && !asked.fill && !from) {what="taking the source's pages";status=turnPages(from_memory,from_bytes,true,true,&new_from);}
    if(!status && !to) {what="taking the target's pages";status=turnPages(to_memory,to_bytes,false,true,&new_to);}
    uint32_t fence=0;
    if(!status)status=copyUnder([&] {
        NativeAdrenoVm *const vm=t.space->vm();
        IOReturn status=kIOReturnSuccess;
        what="mapping a surface";
        if(!asked.fill && !from)status=copyMap(vm,t.from,CopyState::Sources,kCopyFrom,&new_from,from_memory,ArmSmmu4KRead,&from);
        if(!status && !to)status=copyMap(vm,t.to,CopyState::Targets,kCopyTo,&new_to,to_memory,ArmSmmu4KRead|ArmSmmu4KWrite,&to);
        if(status)return status;
        const uint64_t now=turnNow();
        if(from)from->used_us=now;
        to->used_us=now;
        /* One that nobody has used for long goes back to macOS with every copy. */
        bool given=false;
        t.pages([&](TurnPages &p) {if(!given && p.handle && now-p.used_us>kTurnForgetUs) {given=true;(void)turnUnmap(vm,&p);}});
        const baldur_gputurn::Copy real=baldur_mirror::placed(asked,from?from->iova:0,to->iova,t.commands_iova+CopyState::TimesAt+slot*64);
        static_assert(baldur_gputurn::kWords*4<=CopyState::SlotBytes,"the commands fit");
        const uint32_t count=baldur_gputurn::build(real,reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(t.commands.mapping())+slot*CopyState::SlotBytes));
        if(!count)return kIOReturnBadArgument;
        what="giving it to the GPU";
        const NativeAdrenoSubmitBuffer buffer={t.commands_handle,t.commands_iova+slot*CopyState::SlotBytes,count*4};
        const NativeAdrenoSubmitImport imports[2]={{to->handle,3},{from?from->handle:0,1}};
        t.slot[slot].epoch=g.submit->recoveryEpoch();
        t.slot[slot].ended=copyStamps(t,slot)[1];
        g.submit->nextOwner(0);g.submit->nextPriority(0);
        status=g.submit->submit(vm,&buffer,1,kTurnQueue+(uint64_t(TurnDisplays)<<32),&fence,&g.clock,true,imports,from?2:1,nullptr);
        g.submit->nextPriority(-1);
        if(!status)publishSharedStatus();
        return status;
    });
    turnDiscard(&new_from);turnDiscard(&new_to);
    if(status==kIOReturnBusy || status==kIOReturnBadArgument)return status;
    if(status)return copyOff(t,what,status);
    t.slot[slot].fence=fence;t.slot[slot].asked=true;
    *ticket={slot,fence};
    if(++t.count==1)IOLog("BALDUR GpuCopy: first copy given to the GPU, %ux%u to %ux%u, fence %u\n",asked.source.width,asked.source.height,asked.target.width,asked.target.height,fence);
    return kIOReturnSuccess;
}
/* Sleeps until the copy is over and the processors see its pixels. Aborted: the GPU hung in it. us: how long the GPU worked on it. */
IOReturn copyEnd(const CopyTicket &ticket,uint32_t *us)
{
    surfaceWaitFence(ticket.fence);
    IOLockLock(gCopyLock);
    CopyState::Slot &s=gCopies.slot[ticket.slot];
    uint32_t epoch=0;
    IOReturn status=kIOReturnTimeout;
    *us=0;
    if(copyOver(ticket.fence,&epoch)) {
        /* As in turnState(): after somebody's hang the fence alone does not say that it ran. */
        volatile uint64_t *const times=copyStamps(gCopies,ticket.slot);
        const uint64_t begun=times[0],ended=times[1];
        status=epoch==s.epoch || ended!=s.ended?kIOReturnSuccess:kIOReturnAborted;
        if(!status && ended>begun && ended-begun<UINT64_C(19200000))*us=uint32_t((ended-begun)*10/192);
    }
    s.asked=false;
    IOLockUnlock(gCopyLock);
    return status;
}
/* No such display any more: the surfaces' memory is macOS's again. False: a copy still uses some of it. */
bool copyForget()
{
    IOLockLock(gCopyLock);
    CopyState &t=gCopies;
    bool held=false;
    t.pages([&](TurnPages &p) {held=held || p.handle;});
    IOReturn status=!held?kIOReturnSuccess:copyUnder([&] {
        IOReturn status=kIOReturnSuccess;
        t.pages([&](TurnPages &p) {const IOReturn one=turnUnmap(t.space->vm(),&p);if(one)status=one;});
        return status;
    });
    IOLockUnlock(gCopyLock);
    return !status;
}
}

/* SPDX-License-Identifier: MIT */
/* baldur: the GPU turns every picture of macOS's by a quarter onto the panel's buffer (package/BaldurGopDisplay/PanelTurn.cpp decides when, boot
 * argument baldur-gpu-turn), and copies the monitor's into its buffer (package/BaldurDp/BaldurDpCopy.h, debug.baldur_dp_gpu). Each of the two
 * displays has a job of its own, with its own address space, commands and pages: neither waits for the other's. Compressed pictures (PackedPicture.h)
 * only the GPU can read: it unpacks them on the way, or into plain memory of the job's own when the processors have something to do with the pixels
 * (baldur_gputurn_plain). Included at the end of NativeAdrenoPublish.cpp by scripts/build-baldur-adreno840.py: it needs that file's globals.
 *
 * One submission of the kernel's own per picture, in a GPU address space of its own (NativeAdrenoGpuContext::createVm): a fault or a hang in it makes
 * only that address space unusable and is found by the driver's own hang check. The picture's pages are taken from the surface's own memory
 * descriptor and mapped for reading only; the panel's three buffers are mapped once. Baldur has one ring and no preemption, and every submission
 * begins and ends with an idle wait and cache cleaning, so a submission that is given behind WindowServer's reads a finished picture.
 *
 * All calls for one display come one at a time (the panel holds its own lock, the monitor has one thread for it). Nothing here waits for the driver's lock longer than kLockUs. */
#include "GpuTurnPackets.h"
#include "PackedPicture.h"
extern "C" volatile uint32_t native_adreno_io_coherent;   /* IcelandGpuPower.cpp's probe */

namespace {
struct TurnPages {
    void *key=nullptr;                       /* the surface's descriptor, which backing holds, or null */
    uint64_t physical=0,iova=0,handle=0,bytes=0,used_us=0;
    NativeAdrenoMemory backing;
};
struct TurnState {
    enum : unsigned {Pictures=6,Panels=3,Slots=4,SlotBytes=4096,TimesAt=Slots*SlotBytes,CommandBytes=TimesAt+4096};
    NativeAdrenoProcessVm *space=nullptr;
    NativeAdrenoMemory commands;
    uint64_t commands_handle=0,commands_iova=0;
    TurnPages picture[Pictures],panel[Panels],plain;        /* plain: memory of our own that the processors read */
    bool dead=false,active=false;            /* active: a submission whose end nobody has seen yet */
    bool unpacked=false;                     /* a compressed picture has been given: told once */
    int last=1;                              /* how the last one ended */
    uint32_t fence=0,epoch=0,count=0,slot=0;
    unsigned deaths=0;
    uint64_t again_us=0;
    uint64_t given_us=0,ended[Slots]={};     /* ended: the end each slot's stamp last told, to see whether a new one was written */
    uint32_t draw_us=0,all_us=0;
    template<class Each> void pages(Each each) {each(plain);for(TurnPages &p:picture)each(p);for(TurnPages &p:panel)each(p);}
};
enum : unsigned {TurnPanel=0,TurnMonitor=1,TurnDisplays=2};
constinit TurnState gTurnJobs[TurnDisplays];
constexpr uint32_t kTurnLockUs=500,kTurnRetireUs=500;
constexpr uint64_t kTurnQueue=UINT64_C(0xba1d0001)<<32;   /* and the next one: above every client's range */
constexpr uint64_t kTurnForgetUs=20000000;
/* A picture nobody else can read is tried again after a failure, this much later: when there was no memory for it, or when hangs of its own have made
 * the address space unusable. Those restart the GPU for everybody, so they must not follow each other closely. */
constexpr uint64_t kTurnAgainUs=1000000,kTurnAfterHangsUs=10000000;
constexpr uint32_t kTurnPlainUs=4000000;                  /* a hang is found and the GPU restarted within 1.5 s; macOS gives a swap up after 5 */
/* Fixed places in the address space of our own, all where a client's memory begins (4 GiB) or higher: UCHE takes addresses from 1 MiB on for the
 * GPU's internal memory, and the ring's own buffers are below too. Commands and stamps, then the panel's buffers, the pictures, the plain memory. */
constexpr uint64_t kTurnStep=UINT64_C(256)<<20,kTurnCommands=GpuClientVaStart,kTurnPanels=kTurnCommands+kTurnStep,
    kTurnPictures=kTurnPanels+TurnState::Panels*kTurnStep,kTurnPlain=kTurnPictures+TurnState::Pictures*kTurnStep;

uint64_t turnNow() {return g.clock.now_us?g.clock.now_us(g.clock.cookie):0;}

/* The physical pages of a descriptor that somebody else made, wired, as NativeAdrenoMemory::importTask takes them over. caches: the submission cleans
 * them from the processors' before the GPU looks, as for a program's. Without, they are no matter of the submission's: see the shareability below. */
IOReturn turnPages(IOMemoryDescriptor *memory,uint64_t bytes,bool read_only,bool caches,NativeAdrenoPreparedImport *out)
{
    const uint64_t limit=UINT64_C(1)<<g.output_bits;
    memory->retain();
    IOReturn status=memory->prepare();
    if(status) {memory->release();return status;}
    const size_t most=size_t(bytes/4096);
    NativeAdrenoPhysicalSpan *spans=IONewData(NativeAdrenoPhysicalSpan,most);
    size_t count=0;
    if(!spans)status=kIOReturnNoMemory;
    for(uint64_t at=0;!status && at<bytes;) {
        IOByteCount length=0;
        const addr64_t physical=memory->getPhysicalSegment(at,&length,kIOMemoryMapperNone);
        uint64_t step=length&~UINT64_C(4095);
        if(step>bytes-at)step=bytes-at;
        if(!physical || (physical&4095) || !step || physical>=limit || step>limit-physical || NativeAdrenoPoolContains(physical,step))
            {status=kIOReturnUnsupported;break;}
        if(count && physical==spans[count-1].physical+spans[count-1].bytes)spans[count-1].bytes+=step;
        else spans[count++]={at,physical,step};
        at+=step;
    }
    if(status) {
        if(spans)IODeleteData(spans,NativeAdrenoPhysicalSpan,most);
        (void)memory->complete();memory->release();return status;
    }
    *out=NativeAdrenoPreparedImport{};
    out->descriptor=memory;out->spans=spans;out->bytes=size_t(bytes);out->span_count=count;out->span_capacity=most;
    out->address=4096;out->task=kernel_task;out->bits=g.output_bits;out->read_only=read_only;
    out->owner_uncached=!caches || NativeAdrenoPagesUncached(spans,count);
    out->attempted=true;out->status=kIOReturnSuccess;
    return kIOReturnSuccess;
}
void turnDiscard(NativeAdrenoPreparedImport *made)
{
    if(!made->held())return;
    IODeleteData(made->spans,NativeAdrenoPhysicalSpan,made->span_capacity);
    (void)made->descriptor->complete();made->descriptor->release();
    *made=NativeAdrenoPreparedImport{};
}
/* Under g.lock. */
IOReturn turnMap(NativeAdrenoVm *vm,TurnPages *to,uint64_t iova,NativeAdrenoPreparedImport *made,void *key,uint64_t physical,unsigned permissions,bool coherent)
{
    const uint64_t bytes=made->bytes;
    if(bytes>kTurnStep)return kIOReturnBadArgument;
    IOReturn status=to->backing.importTask(kernel_task,4096,size_t(bytes),g.output_bits,size_t(bytes),made);
    if(status)return status;
    uint64_t handle=0;
    status=vm->map(&to->backing,0,iova,permissions,coherent?1:0,coherent?3:2,&handle);
    if(status) {(void)to->backing.release();return status;}
    to->key=key;to->physical=physical;to->iova=iova;to->handle=handle;to->bytes=bytes;to->used_us=turnNow();
    return kIOReturnSuccess;
}
/* Under g.lock, no retirement in flight. Busy: a submission still uses it. One that has ended holds on to it until somebody retires it, and with no
 * other program drawing that is us, as in the driver's own way of freeing (NativeAdrenoUserClient.cpp). */
IOReturn turnUnmap(NativeAdrenoVm *vm,TurnPages *p)
{
    if(!p->handle)return kIOReturnSuccess;
    IOReturn status=vm->unmap(p->handle);
    if(status==kIOReturnBusy) {(void)g.submit->retireCompleted();status=vm->unmap(p->handle);}
    if(status)return status;
    status=p->backing.release();
    p->handle=0;p->key=nullptr;p->physical=0;p->bytes=0;
    return status;
}
template<class State> bool turnSpent(const State &t) {return t.space && t.space->vm() && t.space->vm()->unusable();}
/* Under g.lock: gives an address space back that hangs have made unusable, with all that is mapped in it. */
template<class State> IOReturn turnGiveBack(State &t)
{
    NativeAdrenoVm *const vm=t.space->vm();
    IOReturn status=kIOReturnSuccess;
    t.pages([&](TurnPages &p) {if(!status)status=turnUnmap(vm,&p);});
    if(!status && t.commands_handle && !(status=vm->unmap(t.commands_handle)))t.commands_handle=0;
    if(!status && !(status=g.context->destroyVm(t.space)))t.space=nullptr;
    return status;
}
/* Under g.lock: the address space and the memory for the commands, once. Busy: not yet. */
template<class State> IOReturn turnPrepare(State &t)
{
    if(turnSpent(t)) {
        const IOReturn given=turnGiveBack(t);
        return given?given:kIOReturnBusy;    /* what the caller has looked up is gone: it asks again */
    }
    if(t.commands_handle)return kIOReturnSuccess;
    if(!g.context || g.submit->tableMode()!=2 || g.submit->preemption())return kIOReturnUnsupported;
    IOReturn status=t.space?kIOReturnSuccess:g.context->createVm(&t.space);
    if(!status && !t.space->vm())status=kIOReturnNotReady;
    if(!status && !t.commands.backed())status=t.commands.allocate(State::CommandBytes,g.output_bits,true,State::CommandBytes);
    t.commands_iova=kTurnCommands;
    if(!status)status=t.space->vm()->map(&t.commands,0,t.commands_iova,ArmSmmu4KRead|ArmSmmu4KWrite,0,2,&t.commands_handle);
    return status;
}
/* A picture the engine cannot read as it lies in memory: the processors turn it. Not an error, but told once: it would be so for every one. */
int turnUnfit(uint64_t bytes,uint64_t offset,uint64_t stride,uint32_t width,uint32_t height,uint64_t panel,uint32_t panel_stride)
{
    static bool told;
    if(!told)IOLog("BALDUR GpuTurn: not for the GPU: %ux%u, %llu bytes, offset %llu, stride %llu, panel %#llx, stride %u\n",width,height,(unsigned long long)bytes,
        (unsigned long long)offset,(unsigned long long)stride,(unsigned long long)panel,panel_stride);
    told=true;
    return 1;
}
int turnOff(TurnState &t,const char *what,IOReturn status)
{
    if(t.deaths++<8)IOLog("BALDUR GpuTurn: %s failed (%#x), off%s\n",what,unsigned(status),&t==&gTurnJobs[TurnMonitor]?" for the monitor":"");
    t.dead=true;t.again_us=turnNow()+(turnSpent(t)?kTurnAfterHangsUs:kTurnAgainUs);
    return -1;
}
/* Under g.lock: plain memory of at least that size, mapped for writing. Not cleared: the whole picture is written before anybody reads it. */
IOReturn turnPlain(TurnState &t,uint64_t bytes)
{
    TurnPages &p=t.plain;
    if(p.handle && p.bytes>=bytes)return kIOReturnSuccess;
    IOReturn status=turnUnmap(t.space->vm(),&p);
    if(status)return status;
    if(!p.backing.backed())status=p.backing.allocate(size_t(bytes),g.output_bits,false,size_t(bytes));
    if(!status)status=t.space->vm()->map(&p.backing,0,kTurnPlain,ArmSmmu4KRead|ArmSmmu4KWrite,0,2,&p.handle);
    if(status) {p.handle=0;(void)p.backing.release();return status;}
    p.iova=kTurnPlain;p.bytes=bytes;p.used_us=turnNow();
    return kIOReturnSuccess;
}
/* What happened to the last submission: 1 done (or none given), 0 not yet, -1 lost. Takes no lock.
 * A hang of some program's restarts the GPU and moves the epoch on. The driver then gives every later submission to the ring again under its old
 * fence, so this one is still to be waited for (the ring says nothing in between: not yet). Only the one that hung is passed over, and those of an
 * address space that has become unusable: then the fence is reached, but the stamp at the end was not written. */
int turnState(TurnState &t)
{
    if(!t.active)return t.last;
    uint32_t done[2]={0,0},epoch=0;
    if(!g.submit->hwRingDoneLockFree(done,&epoch) || int32_t(done[0]-t.fence)<0)return 0;
    t.active=false;
    t.all_us=uint32_t(turnNow()-t.given_us);
    /* The GPU's clock before and after, 19.2 MHz. The processor has only ever read these lines. */
    volatile uint64_t *times=reinterpret_cast<volatile uint64_t *>(static_cast<uint8_t *>(t.commands.mapping())+TurnState::TimesAt)+t.slot*8;
    (void)NativeAdrenoMaintainOwnedPages(static_cast<uint8_t *>(t.commands.mapping())+TurnState::TimesAt,4096,NativeAdrenoInvalidate);
    const uint64_t from=times[0],to=times[1];
    t.draw_us=to>from && to-from<UINT64_C(19200000)?uint32_t((to-from)*10/192):0;
    t.last=epoch==t.epoch || to!=t.ended[t.slot]?1:-1;
    t.ended[t.slot]=to;
    return t.last;
}

/* Gives the GPU a picture. panel: the physical address it goes to; 0: into the job's plain memory. */
int turnGive(uint32_t display,void *surface,const baldur_packed::Picture &laid,uint32_t width,uint32_t height,uint32_t turn,uint64_t panel,uint32_t panel_stride,
    uint32_t flags)
{
    TurnState &t=gTurnJobs[display];
    const uint64_t offset=laid.pixels,stride=laid.stride;
    if(t.dead) {
        if(!laid.compressed || turnNow()<t.again_us)return -1;
        t.dead=false;
    } else if(turnSpent(t))return turnOff(t,"the third picture within a minute",kIOReturnAborted);
    if(!__atomic_load_n(&g.published,__ATOMIC_ACQUIRE) || !g.submit || !g.lock || !g.clock.now_us)return 1;
    if(turnState(t)==0)return 1;
    IOMemoryDescriptor *memory=surface?OSDynamicCast(IOMemoryDescriptor,static_cast<OSObject *>(surface)):nullptr;
    const uint64_t picture_bytes=memory?memory->getLength():0;
    const uint64_t panel_bytes=(uint64_t(panel_stride)*(turn?width:height)+4095)&~UINT64_C(4095);
    if(!memory || !picture_bytes || (picture_bytes&4095) || (panel&4095) || (offset&63) || stride>UINT32_MAX || !height ||
        offset>picture_bytes || (picture_bytes-offset)/height<stride || laid.bytes>picture_bytes || picture_bytes>kTurnStep || panel_bytes>kTurnStep ||
        !baldur_gputurn::usable({(UINT64_C(1)<<32)+offset,UINT64_C(1)<<32,uint32_t(stride),panel_stride,width,height,turn,UINT64_C(1)<<32,
            laid.compressed?UINT64_C(1)<<32:0,laid.flagPitch}))
        return turnUnfit(picture_bytes,offset,stride,width,height,panel,panel_stride);
    const uint64_t now=turnNow();
    TurnPages *from=nullptr,*to=nullptr,*free_picture=nullptr,*free_panel=nullptr;
    for(TurnPages &p:t.picture) {
        if(p.handle && p.key==memory && p.bytes==picture_bytes)from=&p;
        else if(!p.handle) {if(!free_picture || free_picture->handle)free_picture=&p;}
        else if(!free_picture || (free_picture->handle && p.used_us<free_picture->used_us))free_picture=&p;
    }
    if(!panel)to=&t.plain;                   /* made and mapped below, under the lock */
    else for(TurnPages &p:t.panel) {
        if(p.handle && p.physical==panel && p.bytes==panel_bytes)to=&p;
        else if(!p.handle && !free_panel)free_panel=&p;
    }
    if(!to && !free_panel)return turnOff(t,"a fourth panel buffer",kIOReturnNoResources);
    /* Wiring and looking up the pages takes a while, so it is done before the driver's lock is taken. */
    NativeAdrenoPreparedImport new_picture{},new_panel{};
    IOReturn status=kIOReturnSuccess;
    if(!from && (status=turnPages(memory,picture_bytes,true,false,&new_picture)))return turnOff(t,"taking the picture's pages",status);
    if(!to) {
        IOMemoryDescriptor *d=IOMemoryDescriptor::withPhysicalAddress(IOPhysicalAddress(panel),IOByteCount(panel_bytes),kIODirectionInOut);
        status=d?turnPages(d,panel_bytes,false,false,&new_panel):kIOReturnNoMemory;
        if(d)d->release();
        if(status) {turnDiscard(&new_picture);return turnOff(t,"taking the panel's pages",status);}
    }
    bool locked=IOLockTryLock(g.lock);
    for(uint32_t waited=0;!locked && waited<kTurnLockUs;waited+=10) {IODelay(10);locked=IOLockTryLock(g.lock);}
    if(!locked) {turnDiscard(&new_picture);turnDiscard(&new_panel);return 1;}
    const char *what="preparing";
    bool later=false;
    if(g.retire_in_flight) {
        uint64_t deadline=0;
        clock_interval_to_deadline(kTurnRetireUs,NSEC_PER_USEC,&deadline);
        later=!waitRetireIdleLockedDeadline(deadline);
    }
    const bool coherent=native_adreno_io_coherent && (flags&1);
    uint32_t fence=0;
    if(!later && (status=turnPrepare(t))==kIOReturnBusy) {later=true;status=kIOReturnSuccess;}
    NativeAdrenoVm *const vm=!later && !status?t.space->vm():nullptr;
    if(vm) {
        if(!to) {
            what="mapping the panel";
            status=turnMap(vm,free_panel,kTurnPanels+uint64_t(free_panel-t.panel)*kTurnStep,&new_panel,nullptr,panel,ArmSmmu4KRead|ArmSmmu4KWrite,false);
            if(!status)to=free_panel;
        } else if(!panel) {
            what="getting plain memory";
            status=turnPlain(t,panel_bytes);
            if(status==kIOReturnBusy) {later=true;status=kIOReturnSuccess;}
        }
        if(!status && !later && !from) {
            what="mapping the picture";
            status=turnUnmap(vm,free_picture);
            if(status==kIOReturnBusy) {later=true;status=kIOReturnSuccess;}
            else if(!status)status=turnMap(vm,free_picture,kTurnPictures+uint64_t(free_picture-t.picture)*kTurnStep,&new_picture,memory,0,ArmSmmu4KRead,coherent);
            if(!status && !later)from=free_picture;
        }
    }
    if(vm && !status && !later) {
        /* At most one surface that has gone is given up per picture, and only when others are in use. */
        auto old=[&](const TurnPages &p) {return p.handle && &p!=from && &p!=to && now>p.used_us && now-p.used_us>kTurnForgetUs;};
        if(old(t.plain))(void)turnUnmap(vm,&t.plain);
        else for(TurnPages &p:t.picture)
            if(old(p)) {(void)turnUnmap(vm,&p);break;}
        t.slot=(t.slot+1)%TurnState::Slots;
        uint32_t *const words=reinterpret_cast<uint32_t *>(static_cast<uint8_t *>(t.commands.mapping())+t.slot*TurnState::SlotBytes);
        static_assert(baldur_gputurn::kWords*4<=TurnState::SlotBytes,"the commands fit");
        const uint32_t count=baldur_gputurn::build({from->iova+offset,to->iova,uint32_t(stride),panel_stride,width,height,turn,
            t.commands_iova+TurnState::TimesAt+t.slot*64,laid.compressed?from->iova:0,laid.flagPitch},words);
        if(!count)later=true;                /* usable() has said yes above */
        else {
            what="giving it to the GPU";
            const NativeAdrenoSubmitBuffer buffer={t.commands_handle,t.commands_iova+t.slot*TurnState::SlotBytes,count*4};
            const NativeAdrenoSubmitImport imports[2]={{from->handle,1},{to->handle,2}};
            t.epoch=g.submit->recoveryEpoch();
            g.submit->nextOwner(0);g.submit->nextPriority(0);
            status=g.submit->submit(vm,&buffer,1,kTurnQueue+(uint64_t(display)<<32),&fence,&g.clock,true,imports,2,nullptr);
            g.submit->nextPriority(-1);
            if(status==kIOReturnBusy) {later=true;status=kIOReturnSuccess;}
            else if(!status) {
                from->used_us=to->used_us=now;
                t.fence=fence;t.given_us=turnNow();t.draw_us=t.all_us=0;t.active=true;++t.count;
                publishSharedStatus();
            }
        }
    }
    IOLockUnlock(g.lock);
    turnDiscard(&new_picture);turnDiscard(&new_panel);
    if(status)return turnOff(t,what,status);
    if(!later && (t.count==1 || (laid.compressed && !t.unpacked)))
        IOLog("BALDUR GpuTurn: first %spicture given to the GPU, %ux%u by %u, picture at %#llx (%u parts, %s), panel %#llx, fence %u\n",laid.compressed?"compressed ":"",
            width,height,turn,(unsigned long long)from->iova,unsigned(from->backing.spanCount()),coherent?"caches asked":"caches not asked",(unsigned long long)panel,fence);
    if(!later && laid.compressed)t.unpacked=true;
    return later?1:0;
}
}

/* 0: given to the GPU. 1: not now. -1: never again. flags: 1, the GPU looks into the processors' caches when it
 * reads the picture. Not the default: the picture was written by the GPU, so memory has it, while the caches may still hold the lines of an older
 * picture from the last time the processors turned one out of the same surface. */
extern "C" {volatile uint32_t baldur_gputurn_paused;}       /* debug.baldur_gpu_turn=0: the processors turn the pictures for now */
extern "C" int baldur_gputurn_submit(uint32_t display,void *surface,const baldur_packed::Picture *laid,uint32_t width,uint32_t height,uint32_t turn,uint64_t panel,
    uint32_t panel_stride,uint32_t flags)
{
    if(display>=TurnDisplays || !laid || !panel)return -1;
    if(display==TurnPanel && __atomic_load_n(&baldur_gputurn_paused,__ATOMIC_RELAXED))return 1;
    return turnGive(display,surface,*laid,width,height,turn,panel,panel_stride,flags);
}

extern "C" int baldur_gputurn_state(uint32_t display,uint32_t *draw_us,uint32_t *all_us)
{
    TurnState &t=gTurnJobs[display<TurnDisplays?display:0];
    const int state=turnState(t);
    if(draw_us)*draw_us=t.draw_us;
    if(all_us)*all_us=t.all_us;
    return state;
}

/* The display has gone: its pictures' memory is macOS's again. False: not all of it yet, ask again. */
extern "C" bool baldur_gputurn_forget(uint32_t display)
{
    if(display>=TurnDisplays)return true;
    TurnState &t=gTurnJobs[display];
    bool held=false;
    for(const TurnPages &p:t.picture)held=held || p.handle;
    held=held || t.plain.handle;
    if(!held)return true;
    if(!g.lock || turnState(t)==0 || !IOLockTryLock(g.lock))return false;
    bool all=!g.retire_in_flight && t.space && t.space->vm();
    if(all)for(TurnPages &p:t.picture)all=!turnUnmap(t.space->vm(),&p) && all;
    if(all)all=!turnUnmap(t.space->vm(),&t.plain);
    IOLockUnlock(g.lock);
    return all;
}

/* Sleeps until the picture is done, at most that long. Woken by the GPU's interrupt like every other waiter of the driver. */
extern "C" int baldur_gputurn_wait(uint32_t display,uint32_t us)
{
    TurnState &t=gTurnJobs[display<TurnDisplays?display:0];
    int state=turnState(t);
    if(state || !us)return state;
    const uint64_t began=turnNow();
    if(!g.wake_lock) {
        while(!(state=turnState(t)) && turnNow()-began<us)IODelay(20);
        return state;
    }
    FenceWaiter self{t.fence,false,nullptr,nullptr};
    const bool woken=g.interrupts && g.wake_by_interrupt;
    IOLockLock(g.wake_lock);
    self.next=g.waiters;if(g.waiters)g.waiters->prev=&self;g.waiters=&self;
    for(;;) {
        self.armed=true;                     /* before the look: an end between the look and the sleep disarms it */
        IOLockUnlock(g.wake_lock);
        state=turnState(t);
        const uint64_t gone=turnNow()-began;
        IOLockLock(g.wake_lock);
        if(state || gone>=us)break;
        const uint32_t left=uint32_t(us-gone),pause=woken?(left<1000?left:1000):50;   /* a lost interrupt costs a millisecond */
        uint64_t deadline=0;
        clock_interval_to_deadline(pause,NSEC_PER_USEC,&deadline);
        if(self.armed)(void)IOLockSleepDeadline(g.wake_lock,&self,deadline,THREAD_UNINT);
    }
    if(self.prev)self.prev->next=self.next;else g.waiters=self.next;
    if(self.next)self.next->prev=self.prev;
    IOLockUnlock(g.wake_lock);
    return state;
}

/* A compressed picture as plain rows, in memory of the job's own that stays as it is until the next call for this display; null: not to be had. For
 * what only the processors do: scaled pictures, and any that the GPU did not bring to the panel itself. Waits for the GPU. */
extern "C" const void *baldur_gputurn_plain(uint32_t display,void *surface,const baldur_packed::Picture *laid,uint32_t width,uint32_t height,uint32_t *stride)
{
    if(display>=TurnDisplays || !laid || !laid->compressed || width>16384)return nullptr;
    TurnState &t=gTurnJobs[display];
    const uint32_t row=(width*4+255)&~255u;
    const uint64_t began=turnNow();
    auto left=[&] {const uint64_t gone=turnNow()-began;return gone<kTurnPlainUs?uint32_t(kTurnPlainUs-gone):0;};
    unsigned lost=0;
    for(unsigned tries=0;tries<4000 && left();++tries) {
        if(baldur_gputurn_wait(display,left())==0)return nullptr;     /* the one before, which may still write */
        const int given=turnGive(display,surface,*laid,width,height,0,0,row,0);
        if(given<0)return nullptr;
        if(given) {IOSleep(1);continue;}
        const int end=baldur_gputurn_wait(display,left());
        if(!end || (end<0 && ++lost==2))return nullptr;
        if(end<0)continue;
        void *const rows=t.plain.backing.mapping();
        if(NativeAdrenoMaintainOwnedPages(rows,size_t(t.plain.bytes),NativeAdrenoInvalidate))return nullptr;
        *stride=row;
        return rows;
    }
    return nullptr;
}

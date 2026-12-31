/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* baldur: IOSurfaceLock waits for the GPU (SurfaceWrites.h says how Apple's kernel asks for it). A program's Metal driver names the surfaces a job writes
 * right after the job went into the GPU's line and before it calls the job scheduled. Included in front of NativeAdrenoPublish.cpp's
 * dispatchWithScanoutWait by scripts/build-baldur-adreno840.py: it needs that file's globals. The switch is debug.baldur_surface_lock. */
#include <kern/thread_call.h>
#include "SurfaceWrites.h"

/* The call, through the same tunnel as the driver's own (NativeAdrenoABI.h ends far below 64). No surfaces: only asks whether this kernel does it. With
 * BaldurSurfacesOnlyRead in the count the job reads them. */
enum : uint32_t {BaldurMethodSurfaceWrites=64,BaldurSurfaceWritesMost=13,BaldurSurfacesOnlyRead=0x80000000u};
struct BaldurAbiSurfaceWrites {uint64_t fence;uint32_t count;uint32_t surface[BaldurSurfaceWritesMost];};
static_assert(sizeof(BaldurAbiSurfaceWrites)==64,"the Metal driver sends exactly this");
/* The next number of ours: {first, last} job in, {begin, end} in ns of the processor's time out (JobTimes.cpp). */
enum : uint32_t {BaldurMethodJobTimes=65};
extern "C" int32_t baldur_job_times_ask(int32_t pid,const void *input,size_t input_size,void *output,size_t output_size);

/* IOSurface's own functions, at Apple's places: baldur_archive_util.py's surface_calls makes a jump for each, under this prefix because the video driver
 * has its own. The control function's pointer is signed for its type, as everywhere in the kernel. */
#define GPU_SURFACE(name) __asm("_baldur_gpu" name)
using BaldurSurfaceControl=void (*)(void *accelerator,void *cache,uint32_t what,uint64_t a,uint64_t b);
OSObject *baldurSurfaceFind(OSObject *root,uint32_t id,task_t task) GPU_SURFACE("__ZN13IOSurfaceRoot13lookupSurfaceEjP4task");
void *baldurSurfaceCache(void *surface,void *accelerator,uint32_t mask,uint32_t plane) GPU_SURFACE("__ZN9IOSurface25deviceCacheForAcceleratorEPvjj");
void baldurCacheControl(void *cache,void *owner,BaldurSurfaceControl) GPU_SURFACE("__ZN20IOSurfaceDeviceCache14setControlFuncEPvPFvS0_PS_jyyE");
void baldurCacheCurrent(void *cache) GPU_SURFACE("__ZN20IOSurfaceDeviceCache10setCurrentEv");

extern "C" volatile uint32_t baldur_surface_lock;
extern "C" int baldur_surface_lock_text(char *out,uint32_t bytes);
extern "C" void baldur_surface_lock_start(void);
volatile uint32_t baldur_surface_lock=0;

namespace {
struct SurfaceKernel;
void surfaceControl(void *,void *cache,uint32_t what,uint64_t,uint64_t);
bool surfaceRetired(uint32_t *issued,uint32_t *retired);
void surfaceWaitFence(uint32_t fence);
IOLock *gSurfaceTableLock=nullptr;

struct SurfaceKernel {
    void *cacheFor(void *surface) {
        /* Mask 1: lockSurface passes over a cache with 0, as if it were the processor's own. */
        void *const cache=g.service?baldurSurfaceCache(surface,g.service,1,0):nullptr;
        if(cache)baldurCacheControl(cache,g.service,surfaceControl);
        return cache;
    }
    void setCurrent(void *cache) {baldurCacheCurrent(cache);}
    void retain(void *cache) {static_cast<OSObject *>(cache)->retain();}
    void release(void *cache) {static_cast<OSObject *>(cache)->release();}
    uint32_t retired() {uint32_t issued=0,done=0;(void)surfaceRetired(&issued,&done);return done;}
    void wait(uint32_t fence) {surfaceWaitFence(fence);}
    void lock() {IOLockLock(gSurfaceTableLock);}
    void unlock() {IOLockUnlock(gSurfaceTableLock);}
};
constinit baldur_surface::Writes<SurfaceKernel> gSurfaceWrites{};
thread_call_t gSurfaceReap=nullptr;
IOService *gSurfaceRoot=nullptr;
/* Jobs named ([1] that write), surfaces of theirs, no room, locks that waited, how long (us), the longest. */
volatile uint32_t gSurfaceJobs[2],gSurfaceCount[2],gSurfaceRefused,gSurfaceWhy,gSurfaceWaits,gSurfaceLongest;
volatile uint64_t gSurfaceWaited;
enum : uint32_t {SurfaceLookUs=100000,SurfaceGiveUpUs=12000000,SurfaceReapMs=50};

void surfaceControl(void *,void *cache,uint32_t what,uint64_t reads,uint64_t) {gSurfaceWrites.control(cache,what,reads!=0);}

/* Looked up once, with the first job: it comes with Apple's IOSurface extension, and whoever has a surface has it running. */
IOService *surfaceRoot()
{
    IOService *root=__atomic_load_n(&gSurfaceRoot,__ATOMIC_ACQUIRE);
    if(root)return root;
    OSDictionary *matching=IOService::nameMatching("IOSurfaceRoot");
    IOService *found=matching?IOService::copyMatchingService(matching):nullptr;
    OSSafeReleaseNULL(matching);
    if(found && !found->metaCast("IOSurfaceRoot"))OSSafeReleaseNULL(found);
    if(!found || __atomic_compare_exchange_n(&gSurfaceRoot,&root,found,false,__ATOMIC_RELEASE,__ATOMIC_ACQUIRE))return found;
    found->release();
    return root;
}

/* False: the GPU is lost, nothing is being written. */
bool surfaceRetired(uint32_t *issued,uint32_t *retired)
{
    uint32_t rings[2]={0,0};
    IOLockLock(g.lock);
    const bool known=g.submit && !g.submit->poisoned() && g.submit->softwareFenceStatus(issued,retired,rings);
    IOLockUnlock(g.lock);
    if(!known)*retired=*issued;
    return known;
}
/* runCore's WaitFence for somebody without a connection: over is the job once it is retired, which is after its pictures' stale lines left the
 * processor's cache. The completion pass wakes every waiter whose job the GPU has finished, once it has retired it. */
void surfaceWaitFence(uint32_t fence)
{
    if(!g.wake_lock || !g.clock.now_us)return;
    FenceWaiter self{fence,false,nullptr,nullptr};
    const uint64_t began=g.clock.now_us(g.clock.cookie);
    uint64_t waited=0;
    bool slept=false;
    IOLockLock(g.wake_lock);
    self.next=g.waiters;if(g.waiters)g.waiters->prev=&self;g.waiters=&self;
    IOLockUnlock(g.wake_lock);
    for(;;) {
        IOLockLock(g.wake_lock);self.armed=true;IOLockUnlock(g.wake_lock);
        uint32_t issued=0,retired=0;
        const bool over=!surfaceRetired(&issued,&retired) || int32_t(retired-fence)>=0;
        waited=g.clock.now_us(g.clock.cookie)-began;
        if(over || waited>=SurfaceGiveUpUs)break;
        uint64_t deadline=0;
        clock_interval_to_deadline(SurfaceLookUs,NSEC_PER_USEC,&deadline);
        IOLockLock(g.wake_lock);
        if(self.armed) {slept=true;(void)IOLockSleepDeadline(g.wake_lock,&self,deadline,THREAD_UNINT);}
        IOLockUnlock(g.wake_lock);
    }
    IOLockLock(g.wake_lock);
    if(self.prev)self.prev->next=self.next;else g.waiters=self.next;
    if(self.next)self.next->prev=self.prev;
    IOLockUnlock(g.wake_lock);
    if(!slept)return;
    __atomic_fetch_add(&gSurfaceWaits,1u,__ATOMIC_RELAXED);__atomic_fetch_add(&gSurfaceWaited,waited,__ATOMIC_RELAXED);
    uint32_t longest=__atomic_load_n(&gSurfaceLongest,__ATOMIC_RELAXED);
    while(waited>longest && !__atomic_compare_exchange_n(&gSurfaceLongest,&longest,uint32_t(waited),true,__ATOMIC_RELAXED,__ATOMIC_RELAXED)) {}
}
/* What is finished goes with the next job that writes a surface; after the last one, this. So a surface nobody has any more is kept 50 ms at most. */
void surfaceReapSoon()
{
    uint64_t deadline=0;
    clock_interval_to_deadline(SurfaceReapMs,NSEC_PER_MSEC,&deadline);
    (void)thread_call_enter_delayed(gSurfaceReap,deadline);
}
void surfaceReapCall(thread_call_param_t,thread_call_param_t) {if(gSurfaceWrites.reap())surfaceReapSoon();}

IOReturn surfacesWrittenBy(const void *input,size_t input_size,size_t output_size)
{
    BaldurAbiSurfaceWrites job{};
    if(!input || input_size!=sizeof(job) || output_size)return kIOReturnBadArgument;
    memcpy(&job,input,sizeof(job));
    const bool writes=!(job.count&BaldurSurfacesOnlyRead);
    job.count&=~BaldurSurfacesOnlyRead;
    if(job.count>BaldurSurfaceWritesMost || job.fence>UINT32_MAX)return kIOReturnBadArgument;
    if(!job.count)return kIOReturnSuccess;
    uint32_t issued=0,retired=0;
    const uint32_t fence=uint32_t(job.fence);
    if(!surfaceRetired(&issued,&retired))return kIOReturnNotReady;
    if(!fence || int32_t(fence-issued)>0)return kIOReturnBadArgument;
    (void)gSurfaceWrites.reap();
    if(int32_t(retired-fence)>=0)return kIOReturnSuccess;
    IOService *const root=surfaceRoot();
    if(!root)return kIOReturnNotReady;
    IOReturn status=kIOReturnSuccess;
    for(uint32_t i=0;i<job.count;++i) {
        /* Only what this program may see. */
        OSObject *const surface=baldurSurfaceFind(root,job.surface[i],current_task());
        if(!surface) {status=kIOReturnNotFound;continue;}
        if(!gSurfaceWrites.used(surface,fence,writes))status=kIOReturnNoResources;
        surface->release();
    }
    __atomic_fetch_add(&gSurfaceJobs[writes],1u,__ATOMIC_RELAXED);__atomic_fetch_add(&gSurfaceCount[writes],job.count,__ATOMIC_RELAXED);
    surfaceReapSoon();
    return status;
}
IOReturn surfacesWritten(const void *input,size_t input_size,size_t output_size)
{
    if(!gSurfaceReap || !__atomic_load_n(&baldur_surface_lock,__ATOMIC_RELAXED))return kIOReturnUnsupported;
    const IOReturn status=surfacesWrittenBy(input,input_size,output_size);
    if(status) {__atomic_fetch_add(&gSurfaceRefused,1u,__ATOMIC_RELAXED);__atomic_store_n(&gSurfaceWhy,uint32_t(status),__ATOMIC_RELAXED);}
    return status;
}
}
extern "C" int baldur_surface_lock_text(char *out,uint32_t bytes)
{
    const uint32_t waits=gSurfaceWaits;
    return snprintf(out,bytes,"%u jobs wrote %u surfaces, %u read %u, %u refused (%x); %u locks waited, %llu us on average, %u at most; %u still in use",
        gSurfaceJobs[1],gSurfaceCount[1],gSurfaceJobs[0],gSurfaceCount[0],gSurfaceRefused,gSurfaceWhy,waits,waits?gSurfaceWaited/waits:0,gSurfaceLongest,gSurfaceWrites.table.count);
}
extern "C" void baldur_surface_lock_start(void)
{
    if(gSurfaceTableLock)return;
    gSurfaceTableLock=IOLockAlloc();
    if(gSurfaceTableLock)gSurfaceReap=thread_call_allocate_with_options(surfaceReapCall,nullptr,THREAD_CALL_PRIORITY_KERNEL,THREAD_CALL_OPTIONS_ONCE);
}

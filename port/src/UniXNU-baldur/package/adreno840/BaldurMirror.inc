/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* baldur: Apple's scaling chip, as far as the window server needs it, done by the GPU. Included at the end of NativeAdrenoPublish.cpp by
 * scripts/build-baldur-adreno840.py, after BaldurGpuTurn.inc.
 *
 * A display that only exists in memory (Screen Mirroring to a TV, Sidecar, a CGVirtualDisplay of some program's) shows what another one shows: for every
 * picture QuartzCore's VirtualDisplay::clone_update has IOSurfaceAccelerator.framework copy a surface. That library opens the driver of Apple's scaling
 * chip, by the class name AppleM2ScalerCSCDriver. Without one QuartzCore logs "Failed to create IOSurfaceAccelerator" and calls abort(): the window
 * server ends, and with it the session and everything that was open. Real displays ask before and have another way.
 *
 * So there is a class of that name here, and Apple's driver, which finds no chip on this board, stays out of the kernel (board.toml; two classes of one
 * name are not possible). What others call in Apple's is at the end of this file. MirrorRequest.h reads the requests, BaldurGpuCopy.inc has the GPU do
 * them, MirrorLine.h keeps their order.
 *
 * How the service behaves is that of the OnePlus Pad 2 Pro port's Sm8750Mirror.h and ScalerStandIn.cpp (BSD-2-Clause-Patent, yzddmr6/onepluspad-2pro-macos,
 * by percyHu1997), which was the first to have one.
 *
 * baldur-mirror=1 on the boot line, or debug.baldur_mirror=1 while it runs: the service appears, and stays until the next restart. */
#include "BaldurGpuCopy.inc"
#include "MirrorLine.h"
#include "../BaldurPlatform/BaldurSwitch.h"
#include <sys/kernel_types.h>

extern "C" {
proc_t current_proc(void);
int csproc_get_platform_binary(proc_t);
const char *cs_identity_get(proc_t);
void baldur_mirror_start(void);
}

/* IOSurface's own functions, as in BaldurSurfaceWrites.inc. */
uint32_t mirrorFormat(const OSObject *) GPU_SURFACE("__ZNK9IOSurface14getPixelFormatEv");
uint64_t mirrorWidth(const OSObject *) GPU_SURFACE("__ZNK9IOSurface8getWidthEv");
uint64_t mirrorHeight(const OSObject *) GPU_SURFACE("__ZNK9IOSurface9getHeightEv");
uint64_t mirrorBase(const OSObject *) GPU_SURFACE("__ZNK9IOSurface13getBaseOffsetEv");
uint64_t mirrorRow(const OSObject *) GPU_SURFACE("__ZNK9IOSurface14getBytesPerRowEv");
uint64_t mirrorAllocation(const OSObject *) GPU_SURFACE("__ZNK9IOSurface14getAllocOffsetEv");
uint32_t mirrorPlanes(const OSObject *) GPU_SURFACE("__ZNK9IOSurface13getPlaneCountEv");
IOMemoryDescriptor *mirrorMemory(const OSObject *) GPU_SURFACE("__ZNK9IOSurface19getMemoryDescriptorEv");
OSObject *mirrorEvent(task_t task,uint32_t port) GPU_SURFACE("__ZN20IOSurfaceSharedEvent14retainFromTaskEP4taskj");
bool mirrorEventWait(OSObject *event,unsigned long long value,unsigned long long deadline) GPU_SURFACE("__ZN20IOSurfaceSharedEvent13waitCompletedEyy");
void mirrorEventSignal(OSObject *event,unsigned long long value) GPU_SURFACE("__ZN20IOSurfaceSharedEvent15signalCompletedEy");

namespace {
struct MirrorJob {
    MirrorJob *next;
    bool sent,waits;                         /* MirrorLine.h's */
    int status;
    baldur_mirror::Request asked;
    baldur_gputurn::Copy copy;
    OSObject *from,*to;                      /* surfaces, with their memory; a write-only request has no source */
    IOMemoryDescriptor *from_memory,*to_memory;
    OSObject *events[2];
    CopyTicket ticket;
    OSAsyncReference64 whom;
};
volatile uint32_t gMirrorOn;
volatile uint32_t gMirrorCopied,gMirrorFailed,gMirrorRefused,gMirrorUnnamed,gMirrorStatus;
volatile uint64_t gMirrorWorked;             /* us of the GPU's for those copied */
const char *volatile gMirrorWhy;             /* the last refusal's reason */
enum : uint32_t {MirrorLookMs=100,MirrorEventMs=5000};

struct MirrorKernel {
    IOLock *mutex=nullptr;
    void lock() {IOLockLock(mutex);}
    void unlock() {IOLockUnlock(mutex);}
    void sleep() {(void)IOLockSleep(mutex,this,THREAD_UNINT);}
    void wake() {IOLockWakeup(mutex,this,true);}
    void pause() {IOSleep(1);}
    uint64_t ms() {return turnNow()/1000;}
    int give(MirrorJob &j)
    {
        IOLockLock(gCopyLock);
        const IOReturn status=copyGive(j.copy,j.from_memory,j.to_memory,&j.ticket);
        IOLockUnlock(gCopyLock);
        if(status)return status;
        /* Programs that lock one of the two surfaces wait for the copy. Without room in that table they would not: then whoever is told does. */
        if(!gSurfaceReap || !gSurfaceWrites.used(j.to,j.ticket.fence,true) || (j.from && !gSurfaceWrites.used(j.from,j.ticket.fence,false)))
            __atomic_fetch_add(&gMirrorUnnamed,1u,__ATOMIC_RELAXED);
        if(gSurfaceReap)surfaceReapSoon();
        return kIOReturnSuccess;
    }
    void await(MirrorJob &j,const bool &closed)
    {
        for(unsigned i=0;i<2;++i)
            for(uint32_t ms=0;j.events[i] && ms<MirrorEventMs && !__atomic_load_n(&closed,__ATOMIC_ACQUIRE);ms+=MirrorLookMs) {
                uint64_t deadline=0;
                clock_interval_to_deadline(MirrorLookMs,NSEC_PER_MSEC,&deadline);
                if(mirrorEventWait(j.events[i],j.asked.events[i].wait,deadline))break;
            }
    }
    int end(MirrorJob &j)
    {
        uint32_t us=0;
        const IOReturn status=copyEnd(j.ticket,&us);
        __atomic_fetch_add(&gMirrorWorked,us,__ATOMIC_RELAXED);
        return status;
    }
    void finish(MirrorJob &j);
    static void drop(MirrorJob *j)
    {
        OSObject *const held[]={j->from,j->to,j->events[0],j->events[1]};
        for(OSObject *o:held)if(o)o->release();
        IOFreeType(j,MirrorJob);
    }
};
using MirrorQueue=baldur_mirror::Line<MirrorKernel,MirrorJob,kIOReturnBusy,kIOReturnTimeout>;
volatile uint32_t gMirrorClients;            /* with the last one the surfaces go back to macOS */

const char *mirrorSurface(OSObject *surface,IOMemoryDescriptor **memory,baldur_mirror::Surface *s)
{
    *memory=mirrorMemory(surface);
    const uint64_t width=mirrorWidth(surface),height=mirrorHeight(surface);
    if(!*memory || mirrorAllocation(surface) || width>UINT32_MAX || height>UINT32_MAX)return "a surface's memory";
    *s={mirrorFormat(surface),uint32_t(width),uint32_t(height),mirrorPlanes(surface),mirrorRow(surface),mirrorBase(surface),(*memory)->getLength()};
    return nullptr;
}
}

/* The name is that of Apple's: the window server's sandbox has it on its list. */
class IOSurfaceAcceleratorClient final : public IOUserClient {
    OSDeclareFinalStructors(IOSurfaceAcceleratorClient)
    task_t task_=nullptr;
    mach_port_t port_=MACH_PORT_NULL;        /* whom to tell; once registered it stays until the client goes */
    MirrorQueue line_;
    static void thread(void *self,wait_result_t);
    const char *look(MirrorJob &j);
public:
    bool initWithTask(task_t task,void *security,UInt32 type,OSDictionary *properties) APPLE_KEXT_OVERRIDE;
    bool start(IOService *provider) APPLE_KEXT_OVERRIDE;
    IOReturn registerNotificationPort(mach_port_t port,UInt32 type,io_user_reference_t reference) APPLE_KEXT_OVERRIDE;
    IOReturn externalMethod(uint32_t selector,IOExternalMethodArguments *a,IOExternalMethodDispatch *,OSObject *,void *) APPLE_KEXT_OVERRIDE;
    IOReturn clientClose() APPLE_KEXT_OVERRIDE;
    void free() APPLE_KEXT_OVERRIDE;
    static void tell(MirrorJob &j) {io_user_reference_t info=j.asked.info;(void)sendAsyncResult64(j.whom,j.status,&info,1);}
};
OSDefineMetaClassAndFinalStructors(IOSurfaceAcceleratorClient,IOUserClient)

namespace {
void MirrorKernel::finish(MirrorJob &j)
{
    /* The events' next values are due whatever became of the picture: others wait for them. */
    for(unsigned i=0;i<2;++i)if(j.events[i])mirrorEventSignal(j.events[i],j.asked.events[i].signal);
    if(j.status)__atomic_store_n(&gMirrorStatus,uint32_t(j.status),__ATOMIC_RELAXED);
    __atomic_fetch_add(j.status?&gMirrorFailed:&gMirrorCopied,1u,__ATOMIC_RELAXED);
    IOSurfaceAcceleratorClient::tell(j);
    drop(&j);
}
}

bool IOSurfaceAcceleratorClient::initWithTask(task_t task,void *security,UInt32 type,OSDictionary *properties)
{
    if(!IOUserClient::initWithTask(task,security,type,properties))return false;
    task_=task;
    line_.kernel.mutex=IOLockAlloc();
    return line_.kernel.mutex && setProperty(kIOUserClientDefaultLockingKey,kOSBooleanTrue);      /* no call while the client closes */
}
bool IOSurfaceAcceleratorClient::start(IOService *provider)
{
    if(!IOUserClient::start(provider))return false;
    thread_t made;
    __atomic_fetch_add(&gMirrorClients,1u,__ATOMIC_ACQ_REL);
    retain();                                /* the thread's */
    if(kernel_thread_start(thread,this,&made)!=KERN_SUCCESS) {
        __atomic_fetch_sub(&gMirrorClients,1u,__ATOMIC_ACQ_REL);
        release();
        return false;
    }
    thread_deallocate(made);
    return true;
}
void IOSurfaceAcceleratorClient::thread(void *self,wait_result_t)
{
    auto *const client=static_cast<IOSurfaceAcceleratorClient *>(self);
    client->line_.run();
    if(__atomic_sub_fetch(&gMirrorClients,1u,__ATOMIC_ACQ_REL)==0)
        for(unsigned tries=0;tries<50 && !__atomic_load_n(&gMirrorClients,__ATOMIC_ACQUIRE) && !copyForget();++tries)IOSleep(20);
    client->release();
    thread_terminate(current_thread());
}
IOReturn IOSurfaceAcceleratorClient::registerNotificationPort(mach_port_t port,UInt32 type,io_user_reference_t)
{
    if(type)return kIOReturnBadArgument;
    line_.kernel.lock();
    const bool taken=!line_.closed && !port_;
    if(taken)port_=port;
    line_.kernel.unlock();
    return taken?kIOReturnSuccess:kIOReturnNotPermitted;
}
/* Everything that can refuse a request is asked while the window server waits for the answer. */
const char *IOSurfaceAcceleratorClient::look(MirrorJob &j)
{
    const baldur_mirror::Request &q=j.asked;
    if(!port_ || !q.callback)return "nobody to tell";
    IOService *const root=surfaceRoot();
    const bool fill=(q.options&baldur_mirror::kWriteOnly)!=0;
    /* Only what the window server may see. */
    j.to=root?baldurSurfaceFind(root,q.destination,task_):nullptr;
    j.from=root && !fill?baldurSurfaceFind(root,q.source,task_):nullptr;
    if(!j.to || (!fill && !j.from))return "no such surface";
    if(j.to==j.from)return "one surface twice";
    baldur_mirror::Surface from{},to{};
    const char *why=mirrorSurface(j.to,&j.to_memory,&to);
    if(!why && !fill)why=mirrorSurface(j.from,&j.from_memory,&from);
    if(!why)why=baldur_mirror::plan(q,fill?nullptr:&from,to,j.copy);
    for(unsigned i=0;i<2 && !why;++i)
        if(q.events[i].port) {
            j.events[i]=mirrorEvent(task_,q.events[i].port);
            if(!j.events[i])why="no such event";
        }
    j.waits=j.events[0] || j.events[1];
    setAsyncReference64(j.whom,port_,q.callback,q.context,task_);
    /* Once for a run of them: the window server asks again with every picture. */
    if(why && __atomic_exchange_n(&gMirrorWhy,why,__ATOMIC_RELAXED)!=why)
        IOLog("BALDUR Mirror: not copied because of %s: options %#llx, %ux%u %#x (%u planes, row %llu) to %ux%u %#x (%u planes, row %llu), events %#x %#x\n",why,
            (unsigned long long)q.options,q.width,q.height,from.format,from.planes,(unsigned long long)from.rowBytes,q.targetWidth,q.targetHeight,to.format,to.planes,
            (unsigned long long)to.rowBytes,q.events[0].port,q.events[1].port);
    return why;
}
IOReturn IOSurfaceAcceleratorClient::externalMethod(uint32_t selector,IOExternalMethodArguments *a,IOExternalMethodDispatch *,OSObject *,void *)
{
    /* 1: IOSurfaceAcceleratorTransformSurface. The library goes on without an answer to everything else it asks (selector 10, a property). */
    if(selector!=1)return kIOReturnUnsupported;
    if(!a || a->scalarInputCount || a->scalarOutputCount || a->structureInputDescriptor || a->structureOutputDescriptor || a->structureOutputSize ||
        !a->structureInput || a->structureInputSize!=sizeof(baldur_mirror::Request))return kIOReturnBadArgument;
    if(current_task()!=task_)return kIOReturnNotPermitted;
    MirrorJob *const job=IOMallocType(MirrorJob);
    memcpy(&job->asked,a->structureInput,sizeof(job->asked));
    if(look(*job)) {
        __atomic_fetch_add(&gMirrorRefused,1u,__ATOMIC_RELAXED);
        MirrorKernel::drop(job);
        return kIOReturnUnsupported;
    }
    if(line_.put(job))return kIOReturnSuccess;
    MirrorKernel::drop(job);
    return kIOReturnNotReady;
}
IOReturn IOSurfaceAcceleratorClient::clientClose()
{
    line_.close();                          /* the thread does what was asked and leaves */
    (void)terminate();
    return kIOReturnSuccess;
}
void IOSurfaceAcceleratorClient::free()
{
    if(port_)(void)releaseNotificationPort(port_);
    if(line_.kernel.mutex)IOLockFree(line_.kernel.mutex);
    IOUserClient::free();
}

class AppleM2ScalerCSCDriver final : public IOService {
    OSDeclareFinalStructors(AppleM2ScalerCSCDriver)
public:
    IOReturn newUserClient(task_t task,void *security,UInt32 type,OSDictionary *properties,IOUserClient **out) APPLE_KEXT_OVERRIDE;
};
OSDefineMetaClassAndFinalStructors(AppleM2ScalerCSCDriver,IOService)

IOReturn AppleM2ScalerCSCDriver::newUserClient(task_t task,void *security,UInt32 type,OSDictionary *properties,IOUserClient **out)
{
    *out=nullptr;
    if(type)return kIOReturnUnsupported;
    /* The window server alone: its copies stand in the GPU's line with the desktop's. Programs have Metal, and so does Apple's video library. */
    proc_t const process=current_proc();
    const char *const identity=process && csproc_get_platform_binary(process)?cs_identity_get(process):nullptr;
    if(task!=current_task() || !identity || strcmp(identity,"com.apple.WindowServer"))return kIOReturnNotPermitted;
    auto *const client=new IOSurfaceAcceleratorClient;
    if(!client)return kIOReturnNoMemory;
    if(client->initWithTask(task,security,type,properties)) {
        if(client->attach(this)) {
            if(client->start(this)) {*out=client;return kIOReturnSuccess;}
            client->detach(this);
        }
    }
    client->release();
    return kIOReturnNoResources;
}

namespace {
struct sysctl_oid gMirrorOid,gMirrorsOid;
/* Once: a service that went while the window server has it would take the session with it. */
bool mirrorPublish()
{
    if(!g.service || !gCopyLock)return false;
    auto *const service=new AppleM2ScalerCSCDriver;
    if(!service)return false;
    const bool there=service->init() && service->attach(g.service) && service->start(g.service);
    if(there)service->registerService();
    else service->release();
    return there;
}
int mirrorSysctl(struct sysctl_oid *oid,void *,int,struct sysctl_req *request)
{
    int changed;
    uint32_t wanted;
    const int error=baldur_switch::number(oid,request,gMirrorOn,0,1,&wanted,&changed);
    if(error || !changed || wanted==gMirrorOn)return error;
    if(!wanted)return EBUSY;                 /* only a restart takes it away */
    if(__atomic_exchange_n(&gMirrorOn,1u,__ATOMIC_ACQ_REL))return 0;
    if(mirrorPublish())return 0;
    gMirrorOn=0;
    return ENXIO;
}
int mirrorsSysctl(struct sysctl_oid *,void *,int,struct sysctl_req *request)
{
    char text[256];
    const uint32_t copied=gMirrorCopied;
    const char *const why=gMirrorWhy;
    const int length=snprintf(text,sizeof text,"%u clients, %u pictures copied (%llu us of the GPU's each), %u failed (%#x), %u refused%s%s, %u that nobody waits for",gMirrorClients,copied,
        (unsigned long long)(copied?gMirrorWorked/copied:0),gMirrorFailed,gMirrorStatus,gMirrorRefused,why?" because of ":"",why?why:"",gMirrorUnnamed);
    return SYSCTL_OUT(request,text,size_t(length<int(sizeof text)?length:int(sizeof text)-1)+1);
}
}
extern "C" void baldur_mirror_start(void)
{
    gCopyLock=IOLockAlloc();
    uint32_t on=0;
    if(PE_parse_boot_argn("baldur-mirror",&on,sizeof on) && on==1)gMirrorOn=mirrorPublish();
    baldur_switch::publish(gMirrorOid,"baldur_mirror",mirrorSysctl,"1: the GPU copies pictures for displays that only exist in memory (Screen Mirroring), until the next restart",
                           baldur_switch::Who::Screen);
    baldur_switch::publishText(gMirrorsOid,"baldur_mirrors",mirrorsSysctl,"Pictures copied for displays that only exist in memory (package/adreno840/BaldurMirror.inc)");
}

/* What IOMobileGraphicsFamily calls in Apple's AppleM2ScalerCSCDriver (26C5035r and 26C91: these three and nothing else). With that driver left out the
 * joining tool binds them here by their names (patches/unixnu/0014). The scheduler is for IOAVHandler, which only Apple's display processor makes: its
 * init() fails without one, as it does without memory for one. */
class IOAsynchronousScheduler {
public:
    static IOAsynchronousScheduler *ioAsynchronousScheduler(int (*)(void *,void *,void *,void *));
    IOReturn startThreadWithAction(int (*)(void *,void *,void *,void *),unsigned *,void *,void *,void *,void *);
};
__attribute__((used)) IOAsynchronousScheduler *IOAsynchronousScheduler::ioAsynchronousScheduler(int (*)(void *,void *,void *,void *)) {return nullptr;}
__attribute__((used)) IOReturn IOAsynchronousScheduler::startThreadWithAction(int (*)(void *,void *,void *,void *),unsigned *,void *,void *,void *,void *) {return kIOReturnUnsupported;}
#include "MirrorFixed.h"

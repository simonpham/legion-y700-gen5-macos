// SPDX-License-Identifier: BSD-2-Clause-Patent
// The network over the USB cable: an ordinary Ethernet interface of macOS whose frames BaldurUsbDevice.cpp carries. Neither built in nor the primary one:
// configd gives it the next free number after the Wi-Fi's en0. The way such a class comes into this kernel is BaldurWifiEther.cpp's; what the frames travel
// in, and the idea, are MiaM1ku's and Leo Zhang's Sm8750UsbNet (gadget/UPSTREAM). Its classes are registered when the interface is made, not at boot.
#include "BaldurUsbEther.h"
#include <IOKit/IOLib.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOBSD.h>
#include <libkern/OSKextLib.h>
#include <libkern/c++/OSMetaClass.h>
#include <libkern/c++/OSString.h>
#include <mach/kmod.h>
extern "C" {
#include <net/bpf.h>                                            // it does not say so itself
}
#include <net/ethernet.h>
#include <net/kpi_interface.h>
#include <string.h>
#include <sys/errno.h>
#include <sys/kpi_mbuf.h>
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-anon-enum-enum-conversion"   // the family's headers mix anonymous enums
#define __PRIVATE_SPI__                                         // the family in the kernelcache uses the controller's slots 2 to 5
#include <IOKit/network/IOEthernetController.h>
#include <IOKit/network/IOEthernetInterface.h>
#include <IOKit/network/IONetworkMedium.h>
#pragma clang diagnostic pop
#include "gadget/Ncm.h"

static_assert(sizeof(IOEthernetController) == BALDUR_WIFI_CONTROLLER_SIZE, "IOEthernetController as in the kernelcache");

extern kmod_info_t g_kernel_kmod_info;
extern "C" void baldur_usb_ether_classes(void) __asm__("__GLOBAL__sub_I_BaldurUsbEther.cpp");

#define ELOG(format, ...) IOLog("BALDUR Usb: network: " format "\n", ##__VA_ARGS__)

namespace {

constexpr uint32_t kQueueBytes = 256 * 1024;                    // a power of two; what waits while the cable is busy: about 170 full frames, 5 ms
constexpr uint32_t kShortest = 60;                              // shorter ones go out with zeros behind them, as a network card sends them

IOLock *gLock;                                                  // the queue, the link and the counts
sm8750usb::ncm::FrameRing gQueue;
bool gUp;
uint32_t gSpeed;
volatile bool gEnabled;
BaldurUsbEtherCounts gCounts;
void (*gWake)(void);
uint8_t gAddress[6];

}  // namespace

class BaldurUsbEtherController : public IOEthernetController {
    OSDeclareDefaultStructors(BaldurUsbEtherController)
    IOEthernetInterface *interface = nullptr;
    const IONetworkMedium *medium = nullptr;

public:
    bool start(IOService *provider) override
    {
        if (!IOEthernetController::start(provider)) return false;
        OSDictionary *media = OSDictionary::withCapacity(1);
        IONetworkMedium *automatic = IONetworkMedium::medium(IOMediumType(kIOMediumEthernetAuto) | IOMediumType(kIOMediumOptionFullDuplex), 480000000ull);
        const bool made = media && automatic && IONetworkMedium::addMedium(media, automatic) && publishMediumDictionary(media);
        medium = made ? IONetworkMedium::getMediumWithType(getMediumDictionary(), automatic->getType()) : nullptr;
        OSSafeReleaseNULL(automatic);
        OSSafeReleaseNULL(media);
        if (!medium || !setSelectedMedium(medium)) return false;
        setLinkStatus(kIONetworkLinkValid, nullptr);
        if (!attachInterface(reinterpret_cast<IONetworkInterface **>(&interface), false)) return false;
        interface->setProperty("IOBuiltin", false);
        interface->setProperty("IOPrimaryInterface", false);
        interface->registerService();
        return true;
    }
    void stop(IOService *provider) override
    {
        if (interface) {
            detachInterface(interface);
            OSSafeReleaseNULL(interface);
        }
        IOEthernetController::stop(provider);
    }
    UInt32 getFeatures() const override { return kIONetworkFeatureNoBSDWait; }   // as en0: its provider is IOResources
    IOReturn getHardwareAddress(IOEthernetAddress *out) override
    {
        if (!out) return kIOReturnBadArgument;
        memcpy(out->bytes, gAddress, sizeof gAddress);
        return kIOReturnSuccess;
    }
    IOReturn enable(IONetworkInterface *) override
    {
        gEnabled = true;
        showLink();
        return kIOReturnSuccess;
    }
    IOReturn disable(IONetworkInterface *) override
    {
        gEnabled = false;
        IOLockLock(gLock);
        gQueue.clear();
        IOLockUnlock(gLock);
        showLink();
        return kIOReturnSuccess;
    }
    // Without an output queue of the family this value is what the socket sees: an errno.
    UInt32 outputPacket(mbuf_t packet, void *) override
    {
        const size_t length = mbuf_pkthdr_len(packet);
        const bool fits = length >= sm8750usb::ncm::kMinFrame && length <= sm8750usb::ncm::kMaxFrame;
        IOLockLock(gLock);
        const bool queued = fits && gUp && gQueue.putWith(static_cast<uint32_t>(length), [packet](uint8_t *to, uint32_t from, uint32_t bytes) {
            return mbuf_copydata(packet, from, bytes, to) == 0;
        });
        if (queued) ++gCounts.sent, gCounts.sentBytes += length;
        else ++gCounts.notSent;
        IOLockUnlock(gLock);
        freePacket(packet);
        if (const ifnet_t to = bsdInterface())
            ifnet_stat_increment_out(to, queued ? 1 : 0, queued ? static_cast<uint32_t>(length) : 0, queued ? 0 : 1);
        if (!queued) return ENOBUFS;
        gWake();
        return 0;
    }
    IOReturn setPromiscuousMode(bool) override { return kIOReturnSuccess; }     // there is only one computer at the other end
    IOReturn setMulticastMode(bool) override { return kIOReturnSuccess; }
    IOReturn setMulticastList(IOEthernetAddress *, UInt32) override { return kIOReturnSuccess; }

    ifnet_t bsdInterface() const { return interface ? interface->getIfnet() : nullptr; }
    void showLink()
    {
        IOLockLock(gLock);
        const bool up = gUp && gEnabled;
        const uint32_t speed = gSpeed;
        IOLockUnlock(gLock);
        if (up) setLinkStatus(kIONetworkLinkValid | kIONetworkLinkActive, medium, speed);
        else setLinkStatus(kIONetworkLinkValid, nullptr);
    }
    void name(char *text, size_t size) const
    {
        OSObject *value = interface ? interface->copyProperty(kIOBSDNameKey) : nullptr;
        const OSString *as = OSDynamicCast(OSString, value);
        strlcpy(text, as ? as->getCStringNoCopy() : "no name yet", size);
        OSSafeReleaseNULL(value);
    }
};
OSDefineMetaClassAndStructors(BaldurUsbEtherController, IOEthernetController)

namespace {

BaldurUsbEtherController *volatile gController;                 // started and registered; it stays for good

BaldurUsbEtherController *controller() {return __atomic_load_n(&gController, __ATOMIC_ACQUIRE);}

const char *publish()
{
    const OSSymbol *name = OSSymbol::withCString("IOEthernetController");
    const bool there = name && OSMetaClass::getMetaClassWithName(name);
    OSSafeReleaseNULL(name);
    if (!there) {
        const OSReturn loaded = OSKextLoadKextWithIdentifier("com.apple.iokit.IONetworkingFamily");
        if (loaded != kOSReturnSuccess && loaded != kOSKextReturnStartStopError) return "loading IONetworkingFamily";
    }
    void *handle = OSMetaClass::preModLoad(g_kernel_kmod_info.name);
    if (!handle) return "class registration";
    baldur_usb_ether_classes();
    if (OSMetaClass::postModLoad(handle) != kOSReturnSuccess) return "class registration";
    IOService *parent = IOService::getResourceService();
    BaldurUsbEtherController *made = OSTypeAlloc(BaldurUsbEtherController);
    const char *failed = nullptr;
    if (!parent || !made || !made->init(nullptr)) {
        failed = "init";
    } else if (!made->attach(parent)) {
        failed = "attach";
    } else if (!made->start(parent)) {
        made->detach(parent);
        failed = "start";
    }
    if (failed) {
        OSSafeReleaseNULL(made);
        return failed;
    }
    made->registerService();
    __atomic_store_n(&gController, made, __ATOMIC_RELEASE);
    made->showLink();                                           // it may have come up meanwhile
    return nullptr;
}

void publishThread(void *, wait_result_t)
{
    // After the Wi-Fi's en0, which is made as soon as the disk is there: then nothing of this can get into its way.
    if (OSDictionary *matching = IOService::resourceMatching(kIOBSDKey)) {
        if (IOService *bsd = IOService::waitForMatchingService(matching)) bsd->release();
        matching->release();
    }
    if (const char *failed = publish()) ELOG("no interface, it failed at: %s", failed);
    else ELOG("the interface is registered");
    (void)thread_terminate(current_thread());
}

mbuf_t gFirst, gLast;                                           // of one block; the USB thread's
uint32_t gBlockFrames, gBlockBytes;

}  // namespace

extern "C" void baldur_usb_ether_start(const uint8_t address[6], void (*wake)(void))
{
    if (gLock) return;
    IOLock *lock = IOLockAlloc();
    gQueue.buf = static_cast<uint8_t *>(IOMallocData(kQueueBytes));
    if (!lock || !gQueue.buf) return ELOG("no memory");
    gQueue.size = kQueueBytes;
    memcpy(gAddress, address, sizeof gAddress);
    gWake = wake;
    gLock = lock;
    thread_t thread = nullptr;
    if (kernel_thread_start(publishThread, nullptr, &thread) == KERN_SUCCESS) thread_deallocate(thread);
}

extern "C" void baldur_usb_ether_link(bool up, uint32_t bitsPerSecond)
{
    if (!gLock) return;
    IOLockLock(gLock);
    gUp = up;
    gSpeed = bitsPerSecond;
    if (!up) gQueue.clear();                                    // nothing old for the next time
    IOLockUnlock(gLock);
    if (BaldurUsbEtherController *to = controller()) to->showLink();
}

extern "C" unsigned baldur_usb_ether_next(uint8_t *to, unsigned room)
{
    if (!gLock) return 0;
    IOLockLock(gLock);
    const uint32_t length = gQueue.peek(), wire = length < kShortest ? kShortest : length;
    const uint32_t taken = length && wire <= room ? gQueue.get(to, length) : 0;
    IOLockUnlock(gLock);
    if (!taken) return 0;
    memset(to + taken, 0, wire - taken);
    return wire;
}

extern "C" bool baldur_usb_ether_receive(const uint8_t *frame, unsigned length)
{
    constexpr size_t kAlign = 2;                                // the IP header behind 14 bytes of Ethernet starts on a multiple of 4
    BaldurUsbEtherController *const to = controller();
    const ifnet_t from = to && gEnabled ? to->bsdInterface() : nullptr;
    unsigned pieces = 1;
    mbuf_t packet = nullptr;
    if (!from || length < sm8750usb::ncm::kMinFrame || length > sm8750usb::ncm::kMaxFrame ||
        mbuf_allocpacket(MBUF_DONTWAIT, length + kAlign, &pieces, &packet) || !packet) {
        ++gCounts.notReceived;
        return false;
    }
    uint8_t *const data = static_cast<uint8_t *>(mbuf_datastart(packet)) + mbuf_leadingspace(packet) + kAlign;
    if (mbuf_next(packet) || mbuf_maxlen(packet) < mbuf_leadingspace(packet) + kAlign + length || mbuf_setdata(packet, data, length)) {
        mbuf_freem(packet);
        ++gCounts.notReceived;
        return false;
    }
    memcpy(data, frame, length);
    mbuf_pkthdr_setlen(packet, length);
    mbuf_pkthdr_setrcvif(packet, from);
    bpf_tap_in(from, DLT_EN10MB, packet, nullptr, 0);
    mbuf_pkthdr_setheader(packet, data);
    mbuf_adj(packet, ETHER_HDR_LEN);
    if (gLast) mbuf_setnextpkt(gLast, packet);
    else gFirst = packet;
    gLast = packet;
    ++gBlockFrames;
    gBlockBytes += length;
    return true;
}

extern "C" void baldur_usb_ether_received(void)
{
    BaldurUsbEtherController *const to = controller();
    mbuf_t const packets = gFirst;
    const uint32_t frames = gBlockFrames, bytes = gBlockBytes;
    gFirst = gLast = nullptr;
    gBlockFrames = gBlockBytes = 0;
    if (!packets) return;
    const ifnet_t from = to->bsdInterface();                    // not null: the frames were made for it
    if (ifnet_input(from, packets, nullptr)) {                  // it has freed them
        gCounts.notReceived += frames;
        return;
    }
    ifnet_stat_increment_in(from, frames, bytes, 0);
    gCounts.received += frames;
    gCounts.receivedBytes += bytes;
}

extern "C" void baldur_usb_ether_counts(BaldurUsbEtherCounts *out, char *name, size_t nameSize)
{
    *out = gCounts;
    BaldurUsbEtherController *const of = controller();
    if (of) of->name(name, nameSize);
    else strlcpy(name, "no interface", nameSize);
}

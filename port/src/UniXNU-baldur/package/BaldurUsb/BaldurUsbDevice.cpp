// SPDX-License-Identifier: BSD-2-Clause-Patent
// The tablet as a device of the computer at the other end of its cable: a network between the two, and a serial port that sends the kernel's log.
// So the tablet's macOS can be reached, and its log read while it runs, without Wi-Fi. Nothing typed at that serial port is read: the only way in is
// the network, with macOS's own login behind it.
//
// Everything here runs on the USB driver's one thread. It sleeps until the controller's interrupt or a frame to send wakes it, or, seldom, until the
// bookkeeping is due (gadget/UsbIdle.h). gadget/ is MiaM1ku's and Leo Zhang's (gadget/UPSTREAM).
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IOLib.h>
#include <kern/clock.h>
#include <kern/thread.h>
#include <stdarg.h>
#include <string.h>
#include <sys/sysctl.h>

#include "BaldurUsbBoard.h"
#include "BaldurUsbDevice.h"
#include "BaldurUsbDeviceRun.h"
#include "BaldurUsbEther.h"
#include "BaldurUsbHost.h"
#include "gadget/LogCursor.h"
#include "gadget/UsbIdle.h"
#include "../BaldurPlatform/BaldurSwitch.h"

// The kernel message buffer (bsd/sys/msgbuf.h), as BootLog.c reads it.
extern "C" {
struct boot_log_msgbuf {int msg_magic, msg_size, msg_bufx, msg_bufr; char *msg_bufc;};
extern struct boot_log_msgbuf *msgbufp;
}

namespace {

using namespace sm8750usb;

uint64_t microseconds()
{
    uint64_t ns = 0;
    absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
    return ns / 1000;
}

// ---------------------------------------------------------------- memory both sides use
// Ordinary, cached memory: the controller sees what the processors' caches hold (dma-coherent, and streamTable() asks for it), as with Apple's host driver.
uint8_t *gMemory;
uint64_t gMemoryAt;

bool memory()                       // for the life of the system
{
    if (gMemory) return true;
    IOBufferMemoryDescriptor *made = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task,
        IOOptionBits(kIODirectionInOut) | IOOptionBits(kIOMemoryPhysicallyContiguous), Layout::kBytes, 0xfffffc000ull);
    if (!made) return false;
    gMemoryAt = made->getPhysicalSegment(0, nullptr, kIOMemoryMapperNone);
    gMemory = gMemoryAt ? static_cast<uint8_t *>(made->getBytesNoCopy()) : nullptr;
    if (gMemory) memset(gMemory, 0, Layout::kBytes);
    return gMemory != nullptr;
}

// ---------------------------------------------------------------- what wakes the thread
volatile uint32_t gWork;            // there is something to do; set before the wake-up, so that none is lost
volatile uint32_t gInterrupts;
Window gCore;

void wake()
{
    __atomic_store_n(&gWork, 1u, __ATOMIC_SEQ_CST);
    thread_wakeup(event_t(&gWork));
}

// Interrupt context. The line is up while the controller holds events and may tell; the thread takes them and lets it tell again.
bool interrupt()
{
    const uint32_t size = gCore.get(dwc3::GEVNTSIZ), count = gCore.get(dwc3::GEVNTCOUNT);
    if (dwc3IrqAction(count, size) != IrqAction::mask) return false;
    gCore.put(dwc3::GEVNTSIZ, size | dwc3::GEVNTSIZ_INTMASK);
    gInterrupts = gInterrupts + 1;
    wake();
    return true;
}

void waitForWork(uint32_t ms)
{
    if (assert_wait_timeout(event_t(&gWork), THREAD_UNINT, ms, NSEC_PER_MSEC) != THREAD_WAITING) return;
    if (__atomic_load_n(&gWork, __ATOMIC_SEQ_CST)) thread_wakeup(event_t(&gWork));       // it came before the wait: this very wait is over
    (void)thread_block(THREAD_CONTINUE_NULL);
}

// ---------------------------------------------------------------- the kernel's log
LogCursor gLog;

void followLog()
{
    if (!msgbufp || !msgbufp->msg_bufc || msgbufp->msg_size <= 0) return;
    const uint32_t size = static_cast<uint32_t>(msgbufp->msg_size), at = static_cast<uint32_t>(msgbufp->msg_bufx);
    if (gLog.cap != size) gLog.init(size, at, size, microseconds());
    else gLog.sync(at, microseconds());
}

unsigned takeLog(uint8_t *to, unsigned room)
{
    const uint32_t ready = gLog.readable();
    uint32_t taken = 0, made = 0;
    for (; taken < ready && made < room; ++taken) {
        const char c = msgbufp->msg_bufc[gLog.index(gLog.sent + taken)];
        if (c) to[made++] = static_cast<uint8_t>(c);                            // the buffer starts out full of zeros
    }
    gLog.consume(taken);
    return made;
}

// ---------------------------------------------------------------- what the device side asks of us
struct KernelHal;
extern Gadget<KernelHal> gGadget;
bool gLogOpen, gUp, gUpNews;
uint32_t gSpeed;
unsigned gNotes;

struct KernelHal : RegisterHal {
    void barrier() const {__asm__ volatile("dsb sy" ::: "memory");}
    uint64_t nowUs() const {return microseconds();}
    uint8_t *dma() const {return gMemory;}
    uint64_t dmaPhys() const {return gMemoryAt;}
    unsigned txFill(unsigned, uint8_t *to, unsigned room) const {return gLogOpen ? takeLog(to, room) : 0;}
    unsigned rxSpace(unsigned) const {return Layout::kOutBytes;}
    void rxData(unsigned, const uint8_t *, unsigned) const {}                   // nobody reads what is typed there
    void lineState(unsigned, uint16_t state) const;
    unsigned netTxNext(uint8_t *to, unsigned room) const {return baldur_usb_ether_next(to, room);}
    unsigned netRxSpace() const {return ncm::kNtbMax;}                          // the frames of a block go to macOS at once
    bool netRxFrame(const uint8_t *from, unsigned length) const {return baldur_usb_ether_receive(from, length);}
    void netRxDone() const {baldur_usb_ether_received();}
    void netLink(bool up, uint32_t bitsPerSecond) const                         // told to macOS after the pass (run())
    {
        gUp = up;
        gSpeed = bitsPerSecond;
        gUpNews = true;
    }
    __attribute__((format(printf, 2, 3))) void note(const char *format, ...) const
    {
        constexpr unsigned most = 300;                                          // the log is small and a computer can ask for ever
        if (gNotes >= most) return;
        char text[400];
        va_list arguments;
        va_start(arguments, format);
        vsnprintf(text, sizeof text, format, arguments);
        va_end(arguments);
        usb_log("device: %s%s", text, ++gNotes == most ? " (no more of these)" : "");
    }
};

KernelHal gHal;
Gadget<KernelHal> gGadget;

void KernelHal::lineState(unsigned, uint16_t state) const
{
    const bool open = state & 1;                                                // DTR: a program has the port open
    if (open == gLogOpen) return;
    gLogOpen = open;
    if (open) (void)gLog.open(true);                                            // the first time all there is, later from where it stopped
    else gLog.close(gGadget.takeInUnconfirmed(kLogPort));
}

// ---------------------------------------------------------------- debug.baldur_usb_link: how it goes, for everybody
volatile bool gRuns;
struct sysctl_oid gLinkOid;

int linkSysctl(struct sysctl_oid *, void *, int, struct sysctl_req *request)
{
    char text[400], name[32] = "no network driver";
    BaldurUsbEtherCounts net = {};
    if (&baldur_usb_ether_counts) baldur_usb_ether_counts(&net, name, sizeof name);
    const GadgetStats &s = gGadget.stats;
    if (!gRuns) {
        strlcpy(text, "not a device now", sizeof text);
    } else {
        snprintf(text, sizeof text,
                 "%s, %s, log %s; %u interrupts, %u resets, %u setups, %u stalls, %u wedges; %s: %llu frames %llu bytes to the computer (%llu not), "
                 "%llu frames %llu bytes from it (%llu not), %u bad blocks", s.configuration ? "in use" : s.connects ? "seen by a computer" : "no computer",
                 gUp ? "network up" : "network down", gLogOpen ? "open" : "closed", gInterrupts, s.resets, s.setups, s.stalls, s.wedges, name, net.sent,
                 net.sentBytes, net.notSent, net.received, net.receivedBytes, net.notReceived, gGadget.netStats.ntbErrors);
    }
    return SYSCTL_OUT(request, text, strlen(text) + 1);
}

// ---------------------------------------------------------------- the life of a session

void tellLink()
{
    if (!gUpNews) return;
    gUpNews = false;
    usb_log("device: the computer has %s the network", gUp ? "taken" : "left");
    baldur_usb_ether_link(gUp, gSpeed);
}

void run(uint32_t id, bool (*wanted)(const DeviceLook &))
{
    uint64_t moved = gHal.nowUs(), heard = moved, quiet = 0;
    for (DeviceLook look = {}; wanted(look); ++look.at) {
        look.seen = gGadget.stats.resets != 0;
        gCore.put(dwc3::GEVNTSIZ, dwc3::GEVNTSIZ_INTMASK | Layout::kEventBytes);        // looked at by hand from here to the wait
        const bool woken = __atomic_exchange_n(&gWork, 0u, __ATOMIC_SEQ_CST) != 0;
        const unsigned events = gGadget.poll();
        followLog();
        gGadget.pump();
        gGadget.tick();
        tellLink();
        if (gGadget.wedged()) {
            uint32_t waited = 0;
            if (gGadget.recoveryAllowed()) {
                ++gGadget.recoveryRow;
                const bool again = gGadget.recover(id >> 16 != 0x5533, &waited);
                usb_log("device: reset after it stuck: %s", again ? "it waits for the computer again" : "NOT DONE");
                tellLink();
                IOSleep(again ? 0 : 1000);
                continue;
            }
            if (!gGadget.recoveryGaveUp) usb_log("device: stuck again and again, left alone until the switch is turned");
            gGadget.recoveryGaveUp = true;
            IOSleep(1000);
            continue;
        }
        if (gGadget.configured()) gGadget.recoveryRow = 0, gGadget.recoveryGaveUp = false;
        const uint64_t now = gHal.nowUs();
        if (events) heard = now;
        if (events || woken) moved = now;
        if (events) continue;                                                           // more may have come meanwhile
        const uint32_t bus = dwc3::dstsLinkState(gHal.rd(dwc3::DSTS));                  // at 480 Mbit/s: 0 awake, 2 a short nap, from 3 on asleep or gone
        if (bus < 3) quiet = 0; else if (!quiet) quiet = now;
        look.unused = quiet ? uint32_t((now - quiet) / 1000) : 0;
        const UsbActivity activity = {gGadget.configured(), gLogOpen, false, gGadget.ep0Active(), gLogOpen && gLog.unsettled(), bus, (now - moved) / 1000,
                                      (now - heard) / 1000};
        gCore.put(dwc3::GEVNTSIZ, Layout::kEventBytes);
        baldur_usb_line_again();
        waitForWork(periodMs(usbTier(activity), kIrqPeriods));
    }
}

}  // namespace

const char *baldur_usb_device(uintptr_t core, uint32_t id, bool (*wanted)(const DeviceLook &))
{
    if (!&baldur_usb_ether_start) return "it was built without the network";
    if (!memory()) return "no memory";
    if (!gLinkOid.oid_handler) baldur_switch::publishText(gLinkOid, "baldur_usb_link", linkSysctl, "the USB port as a computer's device");
    gCore.va = core;
    gHal.core = gCore;
    gLogOpen = gUp = gUpNews = false;
    gNotes = 0;
    if (const char *failed = startDevice(gGadget, gHal, id)) return failed;
    usb_log("device: %u bytes at %#llx; DCFG %08x DCTL %08x DSTS %08x; it waits for the computer", Layout::kBytes, gMemoryAt, gHal.rd(dwc3::DCFG),
            gHal.rd(dwc3::DCTL), gHal.rd(dwc3::DSTS));
    baldur_usb_ether_start(kNetDeviceMac, wake);
    const char *failed = baldur_usb_line_lend(interrupt) ? nullptr : "its interrupt is not available";
    gRuns = !failed;
    if (!failed) run(id, wanted);
    gRuns = false;
    baldur_usb_line_back();
    if (gLogOpen) gHal.lineState(kLogPort, 0);
    if (!gGadget.wedged()) (void)gGadget.sleepDisconnect();                             // the computer sees the plug go
    gUp = false;
    baldur_usb_ether_link(false, 0);
    const GadgetStats &s = gGadget.stats;
    usb_log("device: over: %u interrupts, %u resets, %u setups, %u stalls, %u failed commands, %u wedges", gInterrupts, s.resets, s.setups, s.stalls,
            s.cmdErrors + s.cmdTimeouts, s.wedges);
    return failed;
}

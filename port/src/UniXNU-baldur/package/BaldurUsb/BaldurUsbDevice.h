// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
// The controller as a device of the computer at the other end of the cable (BaldurUsbDevice.cpp). Here is what the model test runs too: how the
// device side is brought up. The device side itself (control transfers, descriptors, network frames) is gadget/, taken over as it is.
#include "BaldurUsbIo.h"
#include "gadget/Dwc3Gadget.h"

namespace {

constexpr unsigned kLogPort = 0, kSerialPorts = 1;      // one serial port besides the network: the kernel's log, one way

struct RegisterHal {
    Window core = {};
    uint32_t rd(uint32_t at) const {return core.get(at);}
    void wr(uint32_t at, uint32_t value) const {core.put(at, value);}
    void udelay(unsigned us) const {usb_pause(us);}
    bool usbcEmpty(uint32_t *detaches) const {return *detaches = 0, false;}     // nobody tells: the 5 V count as there (Controller::enterDevice)
    bool sessionOverride(bool) const {return false;}
};

// Room in the controller for what waits to be sent, in packets of 512 bytes. The most generous that fits; without one the sizes of the reset
// stay, as Linux leaves them.
template <class Hal>
sm8750usb::TxFifoPlan transmitRoom(const Hal &hal, uint32_t id)
{
    using namespace sm8750usb;
    static constexpr uint8_t choices[][2] = {{12, 4}, {4, 2}, {2, 1}};          // the network's, the serial port's
    const uint32_t first = hal.rd(dwc3::GTXFIFOSIZ0), one = hal.rd(dwc3::GHWPARAMS1), six = hal.rd(dwc3::GHWPARAMS6);
    const uint32_t words = txFifoRamWords(one, six, hal.rd(dwc3::GHWPARAMS7));
    const unsigned width = txFifoWordBytes(hal.rd(dwc3::GHWPARAMS0), six, id >> 16 == 0x3332);
    TxFifoPlan plan;
    for (const auto &choice : choices) {
        uint8_t packets[TxFifoPlan::kMax] = {};
        packets[notifyEp(kLogPort)] = packets[kNetNotifyEp] = 1;
        packets[bulkEp(kLogPort)] = choice[1];
        packets[kNetBulkEp] = choice[0];
        plan = planTxFifos(packets, TxFifoPlan::kMax, first, words, width, id >> 16 != 0x5533);
        if (!plan.error) break;
    }
    if (plan.error) {
        usb_log("device: the transmit memory stays as the reset left it: %s (first %08x, %u words of %u bytes)", plan.error, first, words, width);
        plan = TxFifoPlan{};
    } else {
        usb_log("device: transmit memory: words %u to %u of %u, %u bytes each", plan.begin, plan.end, words, width);
    }
    return plan;
}

// The controller is stopped, in its device role, and its DMA is mapped. Null: it waits for the computer. Else the step that failed.
template <class Hal>
const char *startDevice(sm8750usb::Gadget<Hal> &gadget, Hal &hal, uint32_t id)
{
    using namespace sm8750usb;
    uint32_t waited = 0;
    if (((hal.rd(dwc3::GHWPARAMS3) >> 18) & 0x1fu) < kNetInEndpoints) return "it has too few endpoints";
    gadget.bind(&hal, kSerialPorts, kProduct, 0, true);
    if (!gadget.softReset(id >> 16 != 0x5533, &waited)) return "the reset does not end";
    gadget.setTxFifoPlan(transmitRoom(hal, id));
    if (!gadget.init()) return "an endpoint command failed";
    if (!gadget.run(50)) return "it does not run";
    return nullptr;
}

}  // namespace

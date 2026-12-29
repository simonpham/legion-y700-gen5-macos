// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
// BaldurUsbDevice.cpp, for BaldurUsb.cpp.
#include <stdint.h>

// The controller (its registers at core) is stopped, in its device role, with its 5 V told and its DMA mapped. Serves the computer at the other end of the
// cable until wanted() says no, looked at once a second at least. Null, or the step that failed. The controller is stopped again when it comes back.
struct DeviceLook {
    uint32_t at;                                                // the number of this look, from 0
    bool seen;                                                  // a computer has reset it
    uint32_t unused;                                            // ms since the bus went quiet: the computer sleeps or its cable is gone
};
const char *baldur_usb_device(uintptr_t core, uint32_t id, bool (*wanted)(const DeviceLook &));

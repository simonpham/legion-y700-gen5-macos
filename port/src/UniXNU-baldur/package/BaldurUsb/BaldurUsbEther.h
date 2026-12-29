// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
// The tablet's end of the network over the USB cable, as macOS sees it. Built with the Wi-Fi driver (scripts/build-baldur-wifi.py binds classes of
// Apple's network family); without that driver it does not exist, hence weak.
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t sent, sentBytes, notSent, received, receivedBytes, notReceived;
} BaldurUsbEtherCounts;

// Makes the interface once, on a thread of its own; it stays for the life of the system. wake: called when a frame waits to be sent, on any thread.
void baldur_usb_ether_start(const uint8_t address[6], void (*wake)(void)) __attribute__((weak_import));
void baldur_usb_ether_link(bool up, uint32_t bitsPerSecond) __attribute__((weak_import));
// The next frame for the computer, if it fits in room; its length, 0 for none.
unsigned baldur_usb_ether_next(uint8_t *to, unsigned room) __attribute__((weak_import));
// One frame of the computer's (false: dropped), and the end of a block of them. One thread only.
bool baldur_usb_ether_receive(const uint8_t *frame, unsigned length) __attribute__((weak_import));
void baldur_usb_ether_received(void) __attribute__((weak_import));
void baldur_usb_ether_counts(BaldurUsbEtherCounts *out, char *name, size_t nameSize) __attribute__((weak_import));

#ifdef __cplusplus
}
#endif

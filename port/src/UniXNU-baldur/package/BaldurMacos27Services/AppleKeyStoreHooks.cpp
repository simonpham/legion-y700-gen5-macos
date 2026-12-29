// SPDX-License-Identifier: BSD-2-Clause-Patent
// BALDUR board hooks for UniXNU/AppleKeyStoreState (NativeKeyStoreEvents.cpp), and the record of what macOS asks of the key store and what it is told:
// `sysctl -n kern.unixnu_aks_diag` (BootDiagExport.c reads the counters below by their names). Only numbers of calls and their results, never a key.
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOLib.h>
#include <IOKit/IORegistryEntry.h>
#include <pexpert/pexpert.h>
#include <stdint.h>
#include <string.h>
#include "../AksDiagExport.h"

extern "C" {
int proc_selfpid(void);
volatile uint32_t native_aks_opens, native_keyevents_refused_opens, native_aks_calls, native_aks_user_calls, native_aks_overflow_calls, native_aks_last_overflow_sel;
volatile uint32_t native_aks_sel_count[SHENG_AKS_DIAG_SELECTORS], native_aks_user_sel_count[SHENG_AKS_DIAG_SELECTORS];
volatile int32_t native_aks_sel_rc[SHENG_AKS_DIAG_SELECTORS], native_aks_user_sel_rc[SHENG_AKS_DIAG_SELECTORS];
volatile uint32_t native_aks_ring_seq;
struct sheng_aks_ring_entry native_aks_ring[SHENG_AKS_DIAG_RING];

static inline void count(volatile uint32_t &what) { __atomic_fetch_add(&what, 1u, __ATOMIC_RELAXED); }

void native_keyevents_open_refused(void)
{
    count(native_keyevents_refused_opens);
}

bool native_aks_state_enabled(void)
{
    unsigned v = 0;
    return PE_parse_boot_argn("aks", &v, sizeof(v)) && v == 1;
}

uint32_t native_aks_lock_state(void)
{
    uint32_t v = 3; /* 3 = no passcode (default for macOS bring-up) */
    (void)PE_parse_boot_argn("aks-sls", &v, sizeof(v));
    return v;
}

void native_aks_call(uint32_t selector, int32_t result)
{
    count(native_aks_calls);
    if (selector >= SHENG_AKS_DIAG_SELECTORS) {
        count(native_aks_overflow_calls);
        __atomic_store_n(&native_aks_last_overflow_sel, selector, __ATOMIC_RELAXED);
        return;
    }
    count(native_aks_sel_count[selector]);
    // A refusal stays readable: a later good answer to the same question does not hide it.
    if (result || !__atomic_load_n(&native_aks_sel_rc[selector], __ATOMIC_RELAXED)) __atomic_store_n(&native_aks_sel_rc[selector], result, __ATOMIC_RELAXED);
}

int native_aks_per_user_not_found(void)
{
    return 1;
}

int native_aks_soft_screen_lock(void)
{
    return 1;
}

/*
 * baldur-securetoken=1 (baldur-boot-args): the key store makes and checks a user's SecureToken in software (selectors 74-78, 84, 85), which
 * "Open Anyway" in Privacy & Security needs. Absent or anything else: these selectors are unsupported, as before.
 */
int native_aks_secure_token_enabled(void)
{
    unsigned v = 0;
    return PE_parse_boot_argn("baldur-securetoken", &v, sizeof(v)) && v == 1;
}

void native_aks_call_detail(uint32_t selector, uint32_t scalar_in_count, uint64_t scalar_in0, int32_t result)
{
    const int32_t handle = (int32_t)scalar_in0;
    if (scalar_in_count && handle < -3 && selector < SHENG_AKS_DIAG_SELECTORS) {            // a user's own bag of keys
        count(native_aks_user_calls);
        count(native_aks_user_sel_count[selector]);
        __atomic_store_n(&native_aks_user_sel_rc[selector], result, __ATOMIC_RELAXED);
    }
    if (selector == 10 || selector == 11) return;                                           // wrapping and unwrapping keys: far too many for the last 32
    const uint32_t seq = __atomic_add_fetch(&native_aks_ring_seq, 1u, __ATOMIC_ACQ_REL);
    struct sheng_aks_ring_entry &e = native_aks_ring[(seq - 1u) % SHENG_AKS_DIAG_RING];
    __atomic_store_n(&e.seq, 0u, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    __atomic_store_n(&e.pid, (int32_t)proc_selfpid(), __ATOMIC_RELAXED);
    __atomic_store_n(&e.selector, selector, __ATOMIC_RELAXED);
    __atomic_store_n(&e.in_count, scalar_in_count, __ATOMIC_RELAXED);
    __atomic_store_n(&e.in0_i32, handle, __ATOMIC_RELAXED);
    __atomic_store_n(&e.rc, result, __ATOMIC_RELAXED);
    __atomic_store_n(&e.seq, seq, __ATOMIC_RELEASE);
}

void native_aks_opened(void)
{
    count(native_aks_opens);
}

size_t native_aks_device_id(uint8_t *out, size_t capacity)
{
    if (!out || !capacity) {
        return 0;
    }
    uint64_t chip = 0;
    if (IORegistryEntry *chosen = IORegistryEntry::fromPath("/chosen", gIODTPlane)) {
        OSData *id = OSDynamicCast(OSData, chosen->getProperty("unique-chip-id"));
        if (id && id->getLength() >= sizeof(chip)) {
            memcpy(&chip, id->getBytesNoCopy(), sizeof(chip));
        }
        chosen->release();
    }
    if (!chip) {
        return 0;
    }
    size_t n = capacity < sizeof(chip) ? capacity : sizeof(chip);
    memcpy(out, &chip, n);
    return n;
}
}

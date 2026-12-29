// SPDX-License-Identifier: BSD-2-Clause-Patent
// What kern.unixnu_aks_diag tells about the key store's calls: AppleKeyStoreHooks.cpp as it is, read through AksDiagExport.h under the names that
// BootDiagExport.c looks for (declared here as there: a counter of another name does not link). scripts/run-host-tests.sh BaldurMacos27Services
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include "../../AksDiagExport.h"

extern "C" {
extern volatile uint32_t native_keyevents_refused_opens, native_aks_opens, native_aks_calls, native_aks_user_calls, native_aks_overflow_calls, native_aks_last_overflow_sel;
extern volatile uint32_t native_aks_sel_count[SHENG_AKS_DIAG_SELECTORS], native_aks_user_sel_count[SHENG_AKS_DIAG_SELECTORS];
extern volatile int32_t native_aks_sel_rc[SHENG_AKS_DIAG_SELECTORS], native_aks_user_sel_rc[SHENG_AKS_DIAG_SELECTORS];
extern volatile uint32_t native_aks_ring_seq;
extern struct sheng_aks_ring_entry native_aks_ring[SHENG_AKS_DIAG_RING];
void native_aks_call(uint32_t selector, int32_t result);
void native_aks_call_detail(uint32_t selector, uint32_t scalar_in_count, uint64_t scalar_in0, int32_t result);
void native_aks_opened(void);
void native_keyevents_open_refused(void);
int proc_selfpid(void) { return 4711; }
}
#define CHECK(x) do { if (!(x)) { std::printf("line %d: %s\n%s\n", __LINE__, #x, report().c_str()); std::exit(1); } } while (0)

static std::string report()
{
    static struct sheng_aks_diag d;
    static char text[SHENG_AKS_DIAG_TEXT];
    d.opens = native_aks_opens, d.refused_opens = native_keyevents_refused_opens, d.calls = native_aks_calls, d.user_calls = native_aks_user_calls;
    d.overflow_calls = native_aks_overflow_calls, d.last_overflow_sel = native_aks_last_overflow_sel, d.ring_seq = native_aks_ring_seq;
    for (unsigned s = 0; s < SHENG_AKS_DIAG_SELECTORS; ++s) {
        d.count[s] = native_aks_sel_count[s], d.last_rc[s] = native_aks_sel_rc[s];
        d.user_count[s] = native_aks_user_sel_count[s], d.last_user_rc[s] = native_aks_user_sel_rc[s];
    }
    std::memcpy(d.ring, native_aks_ring, sizeof d.ring);
    return {text, sheng_aks_diag_text(&d, text, sizeof text)};
}
static bool has(const char *what) { return report().find(what) != std::string::npos; }
static void call(uint32_t selector, uint32_t count, int32_t first, int32_t result)      // as NativeKeyStoreEvents.cpp ends every call
{
    native_aks_call(selector, result);
    native_aks_call_detail(selector, count, uint64_t(int64_t(first)), result);
}

int main()
{
    const int32_t unsupported = int32_t(0xe00002c7), notFound = int32_t(0xe00002f0);
    CHECK(has("calls=0") && has("selectors: none") && has("recent: none"));
    native_aks_opened(), native_aks_opened(), native_keyevents_open_refused();
    CHECK(has(" opens=2 refused_opens=1 "));
    call(142, 1, 0, unsupported), call(142, 1, 0, unsupported);                     // the question of backlog item 77
    CHECK(has(" 142:2:0xe00002c7") && has("1:pid=4711:sel=142:in=0:rc=0xe00002c7"));
    call(7, 1, 0, notFound), call(7, 1, 0, 0);                                      // refused once: still to be seen
    CHECK(has(" 7:2:0xe00002f0"));
    call(17, 0, 99, 0);
    CHECK(has(" 17:1:0x0") && has(":sel=17:in=none:rc=0x0"));
    call(35, 1, -501, notFound);
    CHECK(has(" user_calls=1 ") && has(" 35:1:0xe00002f0/u1:0xe00002f0") && has(":sel=35:in=-501:"));
    for (int i = 0; i < 100; ++i) call(11, 0, 0, 0);                                // keys unwrapped, often: counted, and the last calls stay what they were
    CHECK(has(" 11:100:0x0") && has(":sel=35:") && !has(":sel=11:"));
    call(0x12345, 0, 0, unsupported);
    CHECK(has(" overflow_calls=1 last_overflow_sel=0x12345"));
    for (uint32_t i = 0; i < 40; ++i) call(200 + i, 0, 0, 0);
    CHECK(!has(":sel=142:") && !has(":sel=207:") && has(":sel=208:") && has(":sel=239:"));
    std::puts("key store record: ok");
}

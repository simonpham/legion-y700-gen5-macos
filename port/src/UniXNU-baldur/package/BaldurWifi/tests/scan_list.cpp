// SPDX-License-Identifier: BSD-2-Clause-Patent
// When macOS is told that its list of networks is new. The lines are BaldurWifiNet.cpp's own: run.sh cuts them out (reports.inc: what the core reports; start.inc: a
// scan goes on the air; read.inc: macOS reads the next network).
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>
#include "WifiScanPolicy.h"

using thread_call_param_t = void *;
enum { kEvScanDone = 10, kEvScanListNew = 15, kScanResult = 1, kErrNoNetwork = 5, kErrDown = 50 };
#undef EIO
#undef ENETDOWN
#define EIO kErrNoNetwork
#define ENETDOWN kErrDown
static void NLOG(const char *, ...) {}
struct nw_bss_info { uint32_t age_ms, freq_mhz; int signal_dbm; };
struct Request { unsigned type, length; };
struct Answer { int network; };
struct Held { uint64_t heardMs; };

static uint64_t clockMs = 100000;
static std::vector<Held> list;
static std::vector<int> told;
static unsigned gScanCursor, gScanning, gResultsLogged;
static uint64_t gScanSinceMs, gScanHeard;
static sheng_wifi_air gAir;
static int radio;                                               // what the radio answers to a scan
static uint64_t bootMs() { return clockMs; }
static void postEvent(int code) { told.push_back(code); }
static bool networkHeld(int i, nw_bss_info &n)
{
    if (i < 0 || size_t(i) >= list.size()) return false;
    n = {uint32_t(clockMs - list[size_t(i)].heardMs), 5180, -50};
    return true;
}
static void fillResult(int &, const nw_bss_info &, unsigned) {}
static int copyOut(const Request &, const void *, size_t) { return 0; }
static int nw_wifi_scan_frequencies(const uint8_t *, size_t, const uint32_t *, size_t) { return radio; }
static void baldur_wifi_wake() {}
static unsigned countries;                                      // how often AirDrop was told to look at the country again
static void baldur_wifi_awdl_country() { ++countries; }
#include "reports.inc"
static int startScan()
{
    const uint64_t now = bootMs();
    const uint8_t *name = nullptr;
    uint32_t nameLength = 0, frequencies = 0;
    uint32_t mhz[64] = {};
#include "start.inc"
    return 0;
}
static int readNext()
{
    const Request rq = {kScanResult, 100};
    Answer out = {};
    switch (rq.type) {
#include "read.inc"
    }
    return -1;
}

static int bad;
static void check(const char *what, bool ok) { if (!ok) { ++bad; printf("BAD  %s\n", what); } }
static unsigned news() { unsigned n = 0; for (int e : told) n += e == kEvScanListNew; told.clear(); return n; }
static void readAll() { while (!readNext()) {} }

int main()
{
    list = {{clockMs - 5000}};
    readAll();
    check("without a scan reading says nothing", !news());

    check("a scan goes on the air", !startScan());
    clockMs += 1000; list.push_back({clockMs}); clockMs += 1000;
    readAll();
    check("read while the scan runs: nothing yet", !news());
    onScanDone();
    readAll();
    check("a scan that heard a network: told when the list has been read, and AirDrop looks at the country", news() == 1 && countries == 1);
    readAll();
    check("and once only", !news());

    startScan(); clockMs += 3000; onScanDone(); readAll();
    check("a scan that heard nothing says nothing", !news());
    cachedScanDone(nullptr, nullptr); readAll();
    check("an answer from memory is no scan", !news());

    startScan();
    cachedScanDone(nullptr, nullptr);
    check("an answer from memory does not end the scan beside it", gScanning == 1);
    radio = 1;
    check("a second one is refused", startScan() == kErrDown);
    check("and the first goes on", gScanning == 1);
    radio = 0; list.push_back({++clockMs}); onScanDone(); readAll();
    check("and is told at its end", news() == 1 && !gScanning);
    radio = 1;
    check("the only one is refused", startScan() == kErrDown);
    check("and none is under way", !gScanning);
    printf("scan_list: %s\n", bad ? "FAILED" : "all passed");
    return bad != 0;
}

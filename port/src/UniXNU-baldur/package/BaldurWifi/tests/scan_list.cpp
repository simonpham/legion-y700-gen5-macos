// SPDX-License-Identifier: BSD-2-Clause-Patent
// When macOS is told that its list of networks is new. The lines are BaldurWifiNet.cpp's own: run.sh cuts them out (reports.inc: what the core reports; start.inc: a
// scan goes on the air; read.inc: macOS reads the next network).
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <map>
#include <thread>
#include <vector>
#include "WifiScanPolicy.h"
#include "ScanReaders.h"

using thread_call_param_t = void *;
enum { kEvScanDone = 10, kEvScanListNew = 15, kScanResult = 1, kErrNoNetwork = 5, kErrDown = 50 };
#undef EIO
#undef ENETDOWN
#define EIO kErrNoNetwork
#define ENETDOWN kErrDown
static void NLOG(const char *, ...) {}
struct nw_bss_info { uint32_t age_ms, freq_mhz; int signal_dbm; uint64_t heard; };
struct Request { unsigned type, length; };
struct Answer { uint64_t network; };
struct Held { uint64_t heardMs; };

static uint64_t clockMs = 100000;
static std::vector<Held> list;
static std::vector<int> told;
static unsigned gScanning, gResultsLogged;
static ScanReaders gScanReaders;
static uint64_t thread = 7;                                     // who asks
static uint64_t gScanSinceMs, gScanHeard;
static sheng_wifi_air gAir;
static int radio;                                               // what the radio answers to a scan
static uint64_t bootMs() { return clockMs; }
static uint64_t thread_tid(int) { return thread; }
static int current_thread() { return 0; }
static void postEvent(int code) { told.push_back(code); }
static bool networkHeld(int i, nw_bss_info &n)
{
    if (i < 0 || size_t(i) >= list.size()) return false;
    n = {uint32_t(clockMs - list[size_t(i)].heardMs), 5180, -50, list[size_t(i)].heardMs};
    return true;
}
static std::map<uint64_t, std::vector<uint64_t>> got;           // the networks each thread was given
static void fillResult(uint64_t &out, const nw_bss_info &n, unsigned) { out = n.heard; }
static int copyOut(const Request &, const void *network, size_t) { got[thread].push_back(*static_cast<const uint64_t *>(network)); return 0; }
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
static bool as(uint64_t who, unsigned count)                    // who reads count networks (more than there are: to the end)
{
    thread = who;
    while (count--) if (readNext()) return false;
    return true;
}
static bool whole(uint64_t who) { std::vector<uint64_t> all; for (Held &h : list) all.push_back(h.heardMs); return got[who] == all; }
static void forget() { got.clear(); }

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

    // Several threads of airportd read at once.
    list.clear(); radio = 0;
    for (int i = 0; i < 10; ++i) list.push_back({clockMs - 100 + uint64_t(i)});
    forget(); as(1, 4); as(2, 3); as(1, 99); as(2, 99);
    check("two readers at once: each gets every network once", whole(1) && whole(2));
    forget(); as(1, 4); thread = 3; startScan(); as(1, 99);
    check("a scan another thread asks for does not begin the list anew under a reader", whole(1));
    onScanDone();
    forget(); as(1, 4); cachedScanDone(nullptr, nullptr); as(1, 99);
    check("nor does an answer from memory, whose list is the same", whole(1));
    forget(); as(1, 4); gScanReaders.over(1); startScan(); forget(); as(1, 99);     // the first line of a request
    check("who asks for a scan reads from the beginning", whole(1));
    onScanDone();
    forget(); as(1, 4); list.erase(list.begin(), list.begin() + 5); onScanDone(); forget(); as(1, 99);
    check("a new list is read from its beginning, though it came in the middle of the old one", whole(1));
    forget(); as(1, 2); clockMs += 1500; forget(); as(1, 99);
    check("a list left unread a while ago is begun anew", whole(1));
    forget(); for (uint64_t t = 1; t <= 40; ++t) as(t, 2);
    clockMs += 10; got[40].clear(); thread = 40; as(40, 99);
    check("more readers than places, all of which stopped: the last one goes on", got[40].size() == list.size() - 2);
    forget(); as(50, 99);
    check("and a new one gets the whole list", whole(50));
    static ScanReaders many;                                    // as many readers as places, for real
    static unsigned wrong;
    std::vector<std::thread> readers;
    for (uint64_t t = 1; t <= ScanReaders::kPlaces; ++t) readers.emplace_back([t] {
        for (unsigned list = 0; list < 3000; ++list) {
            for (unsigned i = 0; i < 20; ++i) {
                if (many.next(t, 5) != i) __atomic_add_fetch(&wrong, 1, __ATOMIC_RELAXED);
                many.read(t, i + 1);
            }
            many.over(t);
        }
    });
    for (std::thread &r : readers) r.join();
    check("eight threads at once, 3000 lists each: every one in order", !wrong);
    printf("scan_list: %s\n", bad ? "FAILED" : "all passed");
    return bad != 0;
}

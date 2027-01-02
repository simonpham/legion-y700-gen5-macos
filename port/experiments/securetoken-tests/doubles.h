// SPDX-License-Identifier: BSD-2-Clause-Patent
// The real, patched NativeKeyStoreEvents.cpp (as the kernel compiles it: KERNEL, not NATIVE_AKS_HOST_TEST) against the doubles in fake/, and what
// client.cpp and password_client.cpp need to go the way a program goes: from open() with its entitlements to externalMethod().
#pragma once
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <vector>
#include <map>
#include <string>
#include <functional>
#define KERNEL 1
#include "NativeKeyStoreEvents.cpp"
using Bytes = std::vector<uint8_t>;

OSBoolean *const kOSBooleanTrue = [] { auto *b = new OSBoolean; b->refs = 1 << 20; return b; }();
const void *gIODTPlane = nullptr;
unsigned g_entitlementReads = 0, g_mallocs = 0, g_frees = 0, g_copyins = 0, g_acmCalls = 0;
static std::map<std::string, unsigned> g_bootArgs;
static std::string g_log;
static bool g_acmThere = true;
static IOReturn g_acmAnswer = 0;
static Bytes g_acmCommand, g_acmContext;
static std::map<uint32_t, Bytes> g_acmData;   // what command 41 finds in the context
static uint32_t g_acmPretends = 0;            // a length it says instead of the real one
static const uint8_t *g_userAt = nullptr;     // what "user memory" is readable
static size_t g_userLength = 0;

uint64_t g_ticks = 0;
std::map<std::string, Node> g_files;
std::map<std::string, Folder> g_folders;
int g_open = 0;
static size_t g_names = 0;                    // the size of a buffer that only held the names of files

void *IOMallocData(size_t n) { ++g_mallocs; return malloc(n); }
void IOFreeData(void *p, size_t n) {
    ++g_frees;
    if (n != g_names) for (size_t i = 0; i < n; ++i) assert(!((uint8_t *)p)[i]);     // the password was in there
    free(p);
}
void IOLog(const char *format, ...) {
    char line[256];
    va_list v;
    va_start(v, format);
    vsnprintf(line, sizeof line, format, v);
    va_end(v);
    g_log += line;
}
extern "C" bool PE_parse_boot_argn(const char *name, void *out, int size) {
    auto it = g_bootArgs.find(name);
    if (it == g_bootArgs.end()) return false;
    assert(size == 4);
    memcpy(out, &it->second, 4);
    return true;
}
extern "C" int proc_selfpid() { return 42; }
extern "C" void read_random(void *p, unsigned n) { arc4random_buf(p, n); }
extern "C" int copyin(user_addr_t from, void *to, size_t n) {
    ++g_copyins;
    const uint8_t *p = (const uint8_t *)(uintptr_t)from;
    if (p < g_userAt || p + n > g_userAt + g_userLength) return 14;
    memcpy(to, p, n);
    return 0;
}
class Acm final : public IOService {
    IOReturn callPlatformFunction(const OSSymbol *name, bool wait, void *a, void *b, void *c, void *d) override {
        assert(name->s == "performCommandV3" && !wait && a && c && d);
        auto *in = (IOMemoryDescriptor *)a;
        g_acmCommand.assign(in->at, in->at + in->length);
        g_acmContext.assign((uint8_t *)d, (uint8_t *)d + 29);
        ++g_acmCalls;
        assert(((uint8_t *)d)[12] == g_acmCommand[4] && !b == (g_acmCommand[4] != 41));
        if (b && !g_acmAnswer) {
            auto *out = (IOMemoryDescriptor *)b;
            const Bytes &v = g_acmData[st::le32(&g_acmCommand[24])];
            assert(*(uint32_t *)c == out->length && v.size() <= out->length);
            memcpy(out->at, v.data(), v.size());
            *(uint32_t *)c = g_acmPretends ? g_acmPretends : (uint32_t)v.size();
        }
        return g_acmAnswer;
    }
};
IOService *IOService::copyMatchingService(OSDictionary *m) { assert(m->match == "AppleCredentialManager"); return g_acmThere ? new Acm : nullptr; }

static Bytes text(const char *s) { return Bytes(s, s + strlen(s)); }
struct Answer { uint32_t rc; Bytes out; uint64_t size; };
static IOUserClient *g_client = nullptr;
// derAt: index of the address/length pair, or -1 for structure input
static Answer call(uint32_t selector, std::vector<uint64_t> scalars, int derAt, const Bytes &der, uint32_t outScalars = 0, size_t room = 4096, bool viaDescriptor = false) {
    IOExternalMethodArguments a;
    Answer r{0, Bytes(room), 0};
    IOMemoryDescriptor *big = nullptr;
    g_userAt = der.data(); g_userLength = der.size();
    if (derAt >= 0) { scalars.insert(scalars.begin() + derAt, {(uint64_t)(uintptr_t)der.data(), der.size()}); }
    else if (viaDescriptor) { a.structureInputDescriptor = big = IOMemoryDescriptor::withAddress((void *)der.data(), der.size(), 1); }
    else { a.structureInput = der.data(); a.structureInputSize = (uint32_t)der.size(); }
    a.scalarInput = scalars.data(); a.scalarInputCount = (uint32_t)scalars.size();
    a.scalarOutput = outScalars ? &r.size : nullptr; a.scalarOutputCount = outScalars;
    a.structureOutput = r.out.data(); a.structureOutputSize = (uint32_t)room;
    r.rc = (uint32_t)g_client->externalMethod(selector, &a);
    r.out.resize(r.rc ? 0 : a.structureOutputSize);
    if (big) { assert(!big->wired); big->release(); }
    assert(g_mallocs == g_frees);
    return r;
}
static void openAs(IOService *service, task *who) {
    if (g_client) { g_client->clientClose(); g_client->release(); g_client = nullptr; }
    assert(service->newUserClient(who, who, 0, &g_client) == 0 && g_client);
}
static unsigned g_checks = 0;
#define CHECK(x) do { if (!(x)) { printf("FAILED line %d: %s\n", __LINE__, #x); exit(1); } ++g_checks; } while (0)

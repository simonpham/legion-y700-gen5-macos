// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test of who may open the audio service (ShengAudioService.cpp), with just enough of IOKit to run it.
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#define CHECK(...) do if (!(__VA_ARGS__)) {std::printf("FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); std::exit(1);} while (0)

typedef int IOReturn;
typedef uint32_t UInt32, IOOptionBits;
enum : IOReturn {kIOReturnSuccess = 0, kIOReturnNotReady = 1, kIOReturnBadArgument = 2, kIOReturnUnsupported = 3};
struct Task {bool ofMacOS; const char *name;};
typedef Task *task_t;
static Task *gCaller;
static std::string gLog;
static int gRequests;

static bool task_get_platform_binary(task_t t) {return t->ofMacOS;}
static void proc_selfname(char *name, int size) {std::snprintf(name, size_t(size), "%s", gCaller->name);}
static int proc_selfpid() {return 321;}
static void IOLog(const char *format, ...)
{
    char line[256];
    va_list list;
    va_start(list, format);
    std::vsnprintf(line, sizeof line, format, list);
    va_end(list);
    gLog += line;
}
struct IOLock {};
static IOLock *IOLockAlloc() {return new IOLock;}
static void IOLockFree(IOLock *l) {delete l;}
static void IOLockLock(IOLock *) {}
static void IOLockUnlock(IOLock *) {}
struct OSObject {virtual ~OSObject() {} virtual void free() {} void release() {} void retain() {}};
struct IOMemoryDescriptor : OSObject {};
struct IOBufferMemoryDescriptor : IOMemoryDescriptor {};
struct IOService : OSObject {
    bool init() {return true;}
    bool attach(IOService *) {return true;}
    void detach(IOService *) {}
    virtual bool start(IOService *) {return true;}
    void setProperty(const char *, const char *) {}
    void registerService() {}
    bool terminate() {return true;}
    static IOService *getPlatform() {static IOService platform; return &platform;}
};
struct IOExternalMethodArguments {uint32_t scalarInputCount, structureInputSize;};
struct IOExternalMethodDispatch {};
struct IOUserClient : IOService {
    virtual bool initWithTask(task_t, void *, UInt32) {return true;}
    virtual IOReturn clientClose() {return 0;}
    virtual IOReturn clientMemoryForType(UInt32, IOOptionBits *, IOMemoryDescriptor **) {return 0;}
    virtual IOReturn externalMethod(uint32_t, IOExternalMethodArguments *, IOExternalMethodDispatch *, OSObject *, void *) {return 0;}
};
static IOService *gService;                     // the class's own allocation keeps a hold of what the driver makes
template <typename T> T *made() {T *t = new T; gService = t; return t;}
#define OSDeclareDefaultStructors(c) public:
#define OSDefineMetaClassAndStructors(c, p)
#define OSTypeAlloc(c) made<c>()
#define OSDynamicCast(c, o) dynamic_cast<c *>(o)
extern "C" IOBufferMemoryDescriptor *sheng_audio_memory(uint32_t type) {static IOBufferMemoryDescriptor m; return type < 5 ? &m : nullptr;}
extern "C" int sheng_audio_request(uint32_t) {++gRequests; return 0;}
#include "../ShengAudioService.cpp"

static bool open(Task &by, ShengAudioUserClient *c)
{
    gCaller = &by;
    return c->initWithTask(&by, nullptr, 0) && c->start(gService);
}
int main()
{
    sheng_audio_service_start();
    CHECK(native_audio_service[0] == 1);
    Task server = {true, "coreaudiod"}, stranger = {false, "listener"};
    ShengAudioUserClient audio, other;
    CHECK(open(server, &audio) && gLog.empty());
    IOExternalMethodArguments none = {};
    CHECK(audio.externalMethod(ShengAudioStartInput, &none, nullptr, nullptr, nullptr) == kIOReturnSuccess && gRequests == 1);
    // A program that is not macOS's own could listen without macOS's question about the microphones: it does not even come in.
    CHECK(!open(stranger, &other) && gLog.find("listener (321) is no program of macOS") != std::string::npos);
    CHECK(audio.clientClose() == kIOReturnSuccess && gRequests == 2);
    std::puts("service: all passed");
}

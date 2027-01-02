// SPDX-License-Identifier: BSD-2-Clause-Patent
// vt/Sm8750VideoVTParavirt.cpp itself with eight programs that send at the same time: every message arrives with its own program's IOSurface numbers.
// They were once read back from the list of the last messages, which all programs write: one film of eight then named another program's picture (28 December).
// And messages the framework left in the queue are announced again.
#include <atomic>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>

// The little of the kernel that file uses.
using IOReturn = int32_t; using UInt32 = uint32_t; using IOOptionBits = uint32_t; using task_t = void *; using proc_t = void *; using mach_port_t = uint32_t;
using io_user_reference_t = uint64_t; using addr64_t = uint64_t;
constexpr IOReturn kIOReturnSuccess = 0, kIOReturnBadArgument = -1, kIOReturnNoMemory = -2, kIOReturnUnsupported = -3, kIOReturnNotPermitted = -4, kIOReturnNoResources = -5,
                   kIOReturnNotReady = -6;
constexpr uint32_t kIODirectionInOut = 3, kIOMemoryKernelUserShared = 0, kIOMemoryPhysicallyContiguous = 0, kIOMapAnywhere = 1, kIOServiceSynchronous = 2, kIOMemoryMapperNone = 0;
constexpr uint32_t page_size = 4096;
static task_t kernel_task;
struct IOLock { std::mutex m; };
static IOLock *IOLockAlloc() { return new IOLock; }
static void IOLockFree(IOLock *l) { delete l; }
static void IOLockLock(IOLock *l) { l->m.lock(); }
static void IOLockUnlock(IOLock *l) { l->m.unlock(); }
static void *IOMalloc(size_t n) { return malloc(n); }
static void IOFree(void *p, size_t) { free(p); }
static void *get_bsdtask_info(task_t t) { return t; }
static int proc_pid(proc_t p) { return int(reinterpret_cast<uintptr_t>(p)); }
static void proc_name(int, char *out, int) { *out = 0; }
static bool PE_parse_boot_argn(const char *, void *, size_t) { return false; }
struct OSDictionary;
struct OSObject {
  virtual ~OSObject() = default;
  virtual void free() { delete this; }
  void retain() {}
  void release() { free(); }
};
#define OSSafeReleaseNULL(p) do { if (p) { (p)->release(); (p) = nullptr; } } while (0)
#define OSDeclareDefaultStructors(name)
#define OSDefineMetaClassAndStructors(name, parent)
#define OSTypeAlloc(type) (new type)
struct IOMemoryMap : OSObject {
  uint64_t at = 0;
  uint64_t getAddress() const { return at; }
};
static thread_local unsigned refuseMappings;                  // the next so many into a program fail, as when its address space is full
class IOMemoryDescriptor : public OSObject {
public:
  std::vector<uint8_t> bytes;
  virtual IOMemoryMap *createMappingInTask(task_t, uint64_t, IOOptionBits) { if (refuseMappings) return --refuseMappings, nullptr; auto *m = new IOMemoryMap; m->at = uint64_t(reinterpret_cast<uintptr_t>(bytes.data())); return m; }
};
struct IOBufferMemoryDescriptor : IOMemoryDescriptor {
  static IOBufferMemoryDescriptor *inTaskWithOptions(task_t, IOOptionBits, size_t n, size_t) { auto *b = new IOBufferMemoryDescriptor; b->bytes.resize(n); return b; }
  static IOBufferMemoryDescriptor *inTaskWithPhysicalMask(task_t t, IOOptionBits o, size_t n, uint64_t) { return inTaskWithOptions(t, o, n, 0); }
  void *getBytesNoCopy() { return bytes.data(); }
  addr64_t getPhysicalSegment(uint64_t, uint64_t *, IOOptionBits) { return 0; }
};
// An entry is its size and its bytes. This queue does not go round: it is as long as the test needs.
struct IODataQueueMemory { uint32_t queueSize, head, tail; uint8_t queue[]; };
class IOSharedDataQueue : public OSObject {
  std::vector<uint8_t> bytes;
protected:
  IODataQueueMemory *dataQueue = nullptr;
  virtual void sendDataAvailableNotification() { ++notifications; }
public:
  static inline thread_local unsigned notifications;
  static IOSharedDataQueue *withCapacity(uint32_t size) { auto *q = new IOSharedDataQueue; q->initWithCapacity(size); return q; }
  bool initWithCapacity(uint32_t size) {
    bytes.assign(sizeof(IODataQueueMemory) + size, 0);
    dataQueue = reinterpret_cast<IODataQueueMemory *>(bytes.data());
    dataQueue->queueSize = size;
    return true;
  }
  IOMemoryDescriptor *getMemoryDescriptor() {
    struct Shared : IOMemoryDescriptor {
      uint64_t at;
      IOMemoryMap *createMappingInTask(task_t t, uint64_t a, IOOptionBits o) override { auto *m = IOMemoryDescriptor::createMappingInTask(t, a, o); if (m) m->at = at; return m; }
    };
    auto *d = new Shared; d->at = uint64_t(reinterpret_cast<uintptr_t>(dataQueue)); return d;
  }
  bool enqueue(void *data, uint32_t size) {
    IODataQueueMemory &q = *dataQueue;
    if (size > q.queueSize - q.tail || sizeof size > q.queueSize - q.tail - size) return false;
    memcpy(q.queue + q.tail, &size, sizeof size);
    memcpy(q.queue + q.tail + sizeof size, data, size);
    const bool empty = q.head == q.tail;
    q.tail += sizeof size + size;
    if (empty) sendDataAvailableNotification();   // IOSharedDataQueue.cpp: silent while anything is left
    return true;
  }
  void *peek() { return dataQueue->head == dataQueue->tail ? nullptr : dataQueue->queue + dataQueue->head; }
  void setNotificationPort(mach_port_t) {}
};
struct IOService : OSObject {
  bool init() { return true; }
  virtual bool start(IOService *) { return true; }
  bool attach(IOService *) { return true; }
  void detach(IOService *) {}
  void setProperty(const char *, const char *) {}
  void setProperty(const char *, uint64_t, unsigned) {}
  void registerService(IOOptionBits) {}
  bool isInactive() const { return true; }
  void terminate() {}
  static IOService *getResourceService() { static IOService s; return &s; }
};
struct IOExternalMethodDispatch;
struct IOExternalMethodArguments {
  const uint64_t *scalarInput; uint32_t scalarInputCount;
  const void *structureInput; uint32_t structureInputSize;
  uint64_t *scalarOutput; uint32_t scalarOutputCount;
};
struct IOUserClient : IOService {
  virtual bool initWithTask(task_t, void *, UInt32, OSDictionary *) { return true; }
  virtual IOReturn clientClose() { return 0; }
  virtual IOReturn externalMethod(uint32_t, IOExternalMethodArguments *, IOExternalMethodDispatch *, OSObject *, void *) { return 0; }
  virtual IOReturn registerNotificationPort(mach_port_t, UInt32, io_user_reference_t) { return 0; }
};
struct sysctl_oid { void *oid_parent; int oid_number, oid_kind; const char *oid_name; int (*oid_handler)(sysctl_oid *, void *, int, struct sysctl_req *); const char *oid_fmt, *oid_descr; int oid_version; };
struct sysctl_req { uint64_t newptr; };
static int sysctl__kern_children;
constexpr int OID_AUTO = -1, CTLTYPE_INT = 2, CTLFLAG_RW = 0, CTLFLAG_LOCKED = 0, CTLFLAG_OID2 = 0, SYSCTL_OID_VERSION = 1;
static int sysctl_handle_int(sysctl_oid *, void *, int, sysctl_req *) { return 0; }
static void sysctl_register_oid(sysctl_oid *) {}
#include "BaldurVideoLog.h"
extern "C" void baldur_video_log(const char *, ...) {}
#include "vt/Sm8750VideoVTParavirt.cpp"

// The host's side: a program of its own for each client, named by its pid.
struct Program { int pid; };
static std::atomic<uint64_t> arrived, foreign;
static thread_local bool (*sendMessage)(void *, const uint8_t *, uint32_t);
static thread_local void *sendTransport;
extern "C" {
void *baldur_video_vthost_client_open(void *transport, bool (*send)(void *, const uint8_t *, uint32_t), task_t, int pid)
{
  sendTransport = transport;
  sendMessage = send;
  return new Program{pid};
}
bool baldur_video_vthost_available(void) { return true; }
void baldur_video_vthost_client_close(void *host) { delete static_cast<Program *>(host); }
int baldur_video_vthost_message(void *host, const uint8_t *, uint32_t, const uint32_t *ids, unsigned count)
{
  const uint32_t pid = uint32_t(static_cast<Program *>(host)->pid);
  ++arrived;
  if (count != 1 + pid % MaxSurfaces) return ++foreign, 0;      // each program names a number of pictures of its own
  for (unsigned i = 0; i < count; ++i) if (ids[i] != pid * 1000 + i) return ++foreign, 0;
  return 0;
}
}

// A queue the program could not be given is not kept: the next call would use its missing mapping, in the kernel.
static void aRefusedMapping()
{
  for (unsigned refused = 1; refused <= 2; ++refused) {
    IOService provider;
    auto *client = new AppleVideoToolboxParavirtualizationUserClient();
    assert(client->initWithTask(reinterpret_cast<task_t>(uintptr_t(77)), nullptr, 0, nullptr) && client->start(&provider));
    refuseMappings = refused;
    if (refused == 1) assert(client->registerNotificationPort(1, 0, 0) == kIOReturnNoMemory);      // no queue, no port on it
    uint64_t in[1] = {FirstSendBytes}, out[3] = {};
    IOExternalMethodArguments a = {in, 1, nullptr, 0, out, 3};
    while (refuseMappings) assert(client->externalMethod(0, &a, nullptr, nullptr, nullptr) == kIOReturnNoMemory && !out[1] && !out[2]);
    a = {in, 1, nullptr, 0, out, 3};
    assert(!client->externalMethod(0, &a, nullptr, nullptr, nullptr) && out[1] && out[2]);
    assert(client->registerNotificationPort(1, 0, 0) == kIOReturnSuccess);
    client->clientClose();
    client->release();
  }
  puts("a refused mapping: the next call makes the queue anew");
}

// The framework's reader (VTParavirtualizationSupport 27.3.1): one notification, then messages until the queue is empty or a handler refuses one, then selector 4.
static void aRefusedMessage()
{
  IOService provider;
  auto *client = new AppleVideoToolboxParavirtualizationUserClient();
  assert(client->initWithTask(reinterpret_cast<task_t>(uintptr_t(78)), nullptr, 0, nullptr) && client->start(&provider));
  uint64_t in[1] = {FirstSendBytes}, out[3] = {};
  IOExternalMethodArguments a = {in, 1, nullptr, 0, out, 3};
  assert(!client->externalMethod(0, &a, nullptr, nullptr, nullptr) && out[2]);
  auto &queue = *reinterpret_cast<IODataQueueMemory *>(uintptr_t(out[2]));
  unsigned &posted = IOSharedDataQueue::notifications, taken = 0, placed = 0;
  posted = 0;
  const auto ready = [&] {
    IOExternalMethodArguments none = {};
    assert(!client->externalMethod(4, &none, nullptr, nullptr, nullptr));
  };
  const auto read = [&] {
    for (bool refused = false; !refused && queue.head != queue.tail;) {
      uint32_t size;
      memcpy(&size, queue.queue + queue.head, sizeof size);
      refused = queue.queue[queue.head + sizeof size] == 'x';
      queue.head += sizeof size + size;
      placed += !refused;
    }
    ready();
  };
  const uint8_t message[] = {'a'}, refused[] = {'x'};
  for (const uint8_t *m : {refused, refused, message, message}) assert(sendMessage(sendTransport, m, 1));
  while (taken != posted) { ++taken; read(); }
  assert(placed == 2 && posted == 3);
  assert(sendMessage(sendTransport, message, 1));   // into an empty queue: its own notification
  while (taken != posted) { ++taken; read(); }
  assert(placed == 3 && posted == 4);

  // A reader without memory for the next message leaves it there. It is told once more, and once for each message sent after that: never without end.
  assert(sendMessage(sendTransport, message, 1) && posted == 5);
  while (taken != posted) { assert(++taken < 20); ready(); }
  assert(posted == 6);
  assert(sendMessage(sendTransport, message, 1) && posted == 6);
  ready();
  ready();
  assert(posted == 7);
  while (taken != posted) { ++taken; read(); }
  assert(placed == 5 && posted == 7);
  client->clientClose();
  client->release();
  puts("a refused message: what lies behind it is announced again");
}

int main()
{
  aRefusedMapping();
  aRefusedMessage();
  constexpr unsigned kPrograms = 8, kMessages = 40000;
  std::vector<std::thread> programs;
  for (unsigned n = 1; n <= kPrograms; ++n) programs.emplace_back([n] {
    IOService provider;
    auto *client = new AppleVideoToolboxParavirtualizationUserClient();
    assert(client->initWithTask(reinterpret_cast<task_t>(uintptr_t(n)), nullptr, 0, nullptr) && client->start(&provider));
    uint64_t in[1 + MaxSurfaces] = {FirstSendBytes}, out[3] = {};
    IOExternalMethodArguments a = {in, 1, nullptr, 0, out, 3};
    assert(!client->externalMethod(0, &a, nullptr, nullptr, nullptr) && out[1]);
    uint8_t uuid[16] = {uint8_t(n)};
    a = {nullptr, 0, uuid, 16, nullptr, 0};
    assert(!client->externalMethod(1, &a, nullptr, nullptr, nullptr));
    uint8_t message[128];
    vtwire::Writer w(message, sizeof message);
    w.header(vtwire::cc("Dbuf"), vtwire::FlagGuestReply, uuid, n);
    w.s32(vtwire::cc(",err"), 0);
    assert(w.ok());
    memcpy(reinterpret_cast<void *>(out[1]), message, w.size());
    in[0] = w.size();
    const unsigned pictures = 1 + n % MaxSurfaces;
    for (unsigned i = 0; i < pictures; ++i) in[1 + i] = n * 1000 + i;
    for (unsigned i = 0; i < kMessages; ++i) {
      uint64_t status[3] = {~0ull};
      a = {in, 1 + pictures, nullptr, 0, status, 1};
      assert(!client->externalMethod(3, &a, nullptr, nullptr, nullptr) && !status[0]);
    }
    client->clientClose();
    client->release();
  });
  for (auto &p : programs) p.join();
  printf("%u programs at once, %llu messages, %llu with another program's pictures\n", kPrograms, (unsigned long long)arrived, (unsigned long long)foreign);
  assert(arrived == uint64_t(kPrograms) * kMessages && !foreign);
  assert(baldur_video_vtpv_messages == kPrograms * kMessages);
  return 0;
}

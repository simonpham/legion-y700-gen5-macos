// Runs command lists of our Metal driver on the tablet's Adreno under Android, through Android's own GPU driver (KGSL), to find the ones
// that stop the GPU. No macOS, nothing written but this program's lines.
//   pm4_probe look                    where the GPU sees this program's memory: the lists are made for that address
//   pm4_probe run LISTS [ROUNDS] [ONLY]   every list ROUNDS times, those whose name contains ONLY; ends after three that stopped the GPU
// A stopped GPU is restarted by Android within seconds; the screen can stand still for so long. Each list gets a context of its own, so a
// restart is charged to that one.
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include "msm_kgsl.h"

enum {LISTS = 1 << 20, TARGET = 128 << 20, WAIT_MS = 8000};
struct head {char name[48]; uint64_t words, bytes;};

static int fd;
static int call(unsigned long request, void *arg)
{
    int r;
    do r = ioctl(fd, request, arg); while (r == -1 && (errno == EINTR || errno == EAGAIN));
    return r;
}
static double seconds(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (argc < 2) return 2;
    fd = open("/dev/kgsl-3d0", O_RDWR | O_CLOEXEC);
    if (fd < 0) return perror("kgsl-3d0"), 1;
    struct kgsl_devinfo info = {0};
    struct kgsl_device_getproperty property = {.type = KGSL_PROP_DEVICE_INFO, .value = &info, .sizebytes = sizeof info};
    call(IOCTL_KGSL_DEVICE_GETPROPERTY, &property);
    struct kgsl_gpuobj_alloc memory = {.size = LISTS + TARGET, .flags = (uint64_t)KGSL_CACHEMODE_WRITECOMBINE << KGSL_CACHEMODE_SHIFT | 21ull << KGSL_MEMALIGN_SHIFT};
    if (call(IOCTL_KGSL_GPUOBJ_ALLOC, &memory)) return perror("memory"), 1;
    struct kgsl_gpuobj_info where = {.id = memory.id};
    if (call(IOCTL_KGSL_GPUOBJ_INFO, &where)) return perror("where"), 1;
    printf("chip 0x%08x, memory at 0x%llx\n", info.chip_id, (unsigned long long)where.gpuaddr);
    uint8_t *map = mmap(NULL, memory.mmapsize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, (off_t)memory.id << 12);
    if (map == MAP_FAILED) return perror("map"), 1;
    if (argc < 3 || strcmp(argv[1], "run")) return 0;

    FILE *lists = fopen(argv[2], "rb");
    if (!lists) return perror(argv[2]), 1;
    uint64_t base = 0;
    if (fread(&base, 8, 1, lists) != 1 || base != where.gpuaddr) return printf("the lists are for 0x%llx: make them again\n", (unsigned long long)base), 1;
    const unsigned rounds = argc > 3 ? strtoul(argv[3], NULL, 0) : 1;
    const char *only = argc > 4 ? argv[4] : "";
    unsigned good = 0, bad = 0, hangs = 0;
    struct head h;
    while (hangs < 3 && fread(&h, sizeof h, 1, lists) == 1) {
        if (h.words * 4 > LISTS || h.bytes > TARGET || fread(map, 4, h.words, lists) != h.words) return puts("a broken list"), 1;
        if (!strstr(h.name, only)) continue;
        uint8_t *target = map + LISTS;
        const uint64_t look = h.bytes < 4096 ? h.bytes : 4096;
        memset(target, 0x5a, look);
        __sync_synchronize();
        struct kgsl_drawctxt_create context = {.flags = KGSL_CONTEXT_SAVE_GMEM | KGSL_CONTEXT_NO_GMEM_ALLOC | KGSL_CONTEXT_PREAMBLE | KGSL_CONTEXT_NO_FAULT_TOLERANCE};
        if (call(IOCTL_KGSL_DRAWCTXT_CREATE, &context)) return perror("context"), 1;
        const double start = seconds();
        int stopped = 0, error = 0;
        for (unsigned i = 0; i < rounds && !stopped; ++i) {
            struct kgsl_command_object list = {.gpuaddr = where.gpuaddr, .size = h.words * 4, .flags = KGSL_CMDLIST_IB, .id = memory.id};
            struct kgsl_gpu_command job = {.flags = KGSL_CMDBATCH_SUBMIT_IB_LIST, .cmdlist = (uintptr_t)&list, .cmdsize = sizeof list, .numcmds = 1, .context_id = context.drawctxt_id};
            if (call(IOCTL_KGSL_GPU_COMMAND, &job)) {stopped = 1, error = errno; break;}
            struct kgsl_device_waittimestamp_ctxtid wait = {.context_id = context.drawctxt_id, .timestamp = job.timestamp, .timeout = WAIT_MS};
            if (call(IOCTL_KGSL_DEVICE_WAITTIMESTAMP_CTXTID, &wait)) stopped = 1, error = errno;
        }
        uint32_t reset = context.drawctxt_id;
        struct kgsl_device_getproperty ask = {.type = KGSL_PROP_GPU_RESET_STAT, .value = &reset, .sizebytes = sizeof reset};
        if (call(IOCTL_KGSL_DEVICE_GETPROPERTY, &ask)) reset = ~0u;
        const double took = seconds() - start;
        unsigned same = 0;
        for (uint64_t i = 0; i < look; ++i) same += target[i] == 0x5a;
        const int hung = stopped || reset, fine = !hung && same < look;     // small textures have padding
        fine ? ++good : ++bad;
        hangs += hung;
        if (!fine || argc > 4)
            printf("%-28s %s (%s, reset %u) after %.0f ms, first bytes %02x %02x %02x %02x, untouched %u of %u\n", h.name, fine ? "ok" : hung ? "STOPPED THE GPU" : "wrote nothing",
                   error ? strerror(error) : "no error", reset, took * 1e3, target[0], target[1], target[2], target[3], same, (unsigned)look);
        struct kgsl_drawctxt_destroy gone = {.drawctxt_id = context.drawctxt_id};
        call(IOCTL_KGSL_DRAWCTXT_DESTROY, &gone);
    }
    printf("%u fine, %u bad, %u rounds each\n", good, bad, rounds);
    return bad ? 1 : 0;
}

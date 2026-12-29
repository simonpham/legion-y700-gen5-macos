// The kernel's own commands for the 2D engine (GpuTurnPackets.h, as they go into an image) on the tablet's Adreno under Android: the engine makes a
// compressed picture out of a plain one, then the kernel's commands read it, as it is and turned both ways, and every pixel is compared. No macOS,
// nothing written but this program's lines.
//   blit_probe                    ends after the first list that stopped the GPU; Android restarts it within seconds
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <initializer_list>
#include "msm_kgsl.h"
#include "PackedPicture.h"
#include "GpuTurnPackets.h"

namespace {
constexpr uint64_t kLists = 1 << 20, kRoom = 64 << 20, kAll = kLists + 3 * kRoom;       // the commands, then the plain, the compressed and the read picture
int fd;
uint8_t *map;
uint64_t gpu;
uint32_t object;

int call(unsigned long request, void *arg)
{
    int r;
    do r = ioctl(fd, request, arg); while (r == -1 && (errno == EINTR || errno == EAGAIN));
    return r;
}

// Runs the commands at the start of the memory. Microseconds by the GPU's clock; < 0: it did not end.
double run(uint32_t words)
{
    __sync_synchronize();
    kgsl_drawctxt_create context = {};
    context.flags = KGSL_CONTEXT_SAVE_GMEM | KGSL_CONTEXT_NO_GMEM_ALLOC | KGSL_CONTEXT_PREAMBLE | KGSL_CONTEXT_NO_FAULT_TOLERANCE;
    if (call(IOCTL_KGSL_DRAWCTXT_CREATE, &context)) return perror("context"), -1;
    kgsl_command_object list = {};
    list.gpuaddr = gpu, list.size = words * 4, list.flags = KGSL_CMDLIST_IB, list.id = object;
    kgsl_gpu_command job = {};
    job.flags = KGSL_CMDBATCH_SUBMIT_IB_LIST, job.cmdlist = uintptr_t(&list), job.cmdsize = sizeof list, job.numcmds = 1, job.context_id = context.drawctxt_id;
    bool bad = call(IOCTL_KGSL_GPU_COMMAND, &job);
    kgsl_device_waittimestamp_ctxtid wait = {};
    wait.context_id = context.drawctxt_id, wait.timestamp = job.timestamp, wait.timeout = 8000;
    bad = bad || call(IOCTL_KGSL_DEVICE_WAITTIMESTAMP_CTXTID, &wait);
    uint32_t reset = context.drawctxt_id;
    kgsl_device_getproperty ask = {};
    ask.type = KGSL_PROP_GPU_RESET_STAT, ask.value = &reset, ask.sizebytes = sizeof reset;
    if (call(IOCTL_KGSL_DEVICE_GETPROPERTY, &ask) || reset) bad = true;
    kgsl_drawctxt_destroy gone = {};
    gone.drawctxt_id = context.drawctxt_id;
    call(IOCTL_KGSL_DRAWCTXT_DESTROY, &gone);
    const volatile uint64_t *times = reinterpret_cast<volatile uint64_t *>(map + 65536);
    return bad ? -1 : double(times[1] - times[0]) / 19.2;
}

// The other way round, for this test only: plain rows in, a compressed picture out. build()'s list with the two sides' descriptions exchanged.
uint32_t compress(const baldur_gputurn::Blit &from, uint64_t tiles, uint32_t row, uint64_t flags, uint32_t flagPitch, uint32_t *out)
{
    using namespace baldur_gputurn::detail;
    const uint32_t n = baldur_gputurn::build(from, out);
    unsigned found = 0;
    for (uint32_t i = 0; n && i + 5 < n; ++i) {
        if (out[i] == type4(0xb2c0, 5)) out[i + 1] |= kBlueFirst, ++found;             // the tiles hold red first
        if (out[i] == type4(0x8c17, 4)) out[i + 1] |= kCompressed, out[i + 2] = uint32_t(tiles), out[i + 3] = uint32_t(tiles >> 32), out[i + 4] = row >> 6, ++found;
        if (out[i] == type4(0x8c20, 3)) out[i + 1] = uint32_t(flags), out[i + 2] = uint32_t(flags >> 32), out[i + 3] = flagPitch, ++found;
    }
    return found == 3 ? n : 0;
}
}  // namespace

int main()
{
    setvbuf(stdout, nullptr, _IOLBF, 0);
    fd = open("/dev/kgsl-3d0", O_RDWR | O_CLOEXEC);
    if (fd < 0) return perror("kgsl-3d0"), 1;
    kgsl_gpuobj_alloc memory = {};
    memory.size = kAll, memory.flags = uint64_t(KGSL_CACHEMODE_WRITECOMBINE) << KGSL_CACHEMODE_SHIFT | 21ull << KGSL_MEMALIGN_SHIFT;
    if (call(IOCTL_KGSL_GPUOBJ_ALLOC, &memory)) return perror("memory"), 1;
    kgsl_gpuobj_info where = {};
    where.id = object = memory.id;
    if (call(IOCTL_KGSL_GPUOBJ_INFO, &where)) return perror("where"), 1;
    gpu = where.gpuaddr;
    map = static_cast<uint8_t *>(mmap(nullptr, memory.mmapsize, PROT_READ | PROT_WRITE, MAP_SHARED, fd, off_t(memory.id) << 12));
    if (map == MAP_FAILED) return perror("map"), 1;
    uint32_t *const list = reinterpret_cast<uint32_t *>(map);
    uint8_t *const plain = map + kLists, *const packed = plain + kRoom, *const back = packed + kRoom;
    const uint64_t plainAt = gpu + kLists, packedAt = plainAt + kRoom, backAt = packedAt + kRoom, times = gpu + 65536;
    unsigned bad = 0;
    static uint32_t line[16384], got[16384];
    static const uint32_t kSizes[][2] = {{640, 480}, {1000, 778}, {2560, 1440}, {3040, 1904}, {3840, 2160}};
    for (const auto &s : kSizes) {
        const uint32_t w = s[0], h = s[1];
        baldur_packed::Picture p;
        if (!baldur_packed::find(baldur_packed::kBgra, w, h, 1ull << 32, p) || p.bytes > kRoom) return puts("no layout"), 1;
        const uint32_t row = (w * 4 + 255) & ~255u;
        // Flat, like windows; a slope, like a wallpaper; noise, which cannot be compressed.
        const auto pixel = [=](uint32_t x, uint32_t y) -> uint32_t {
            const uint32_t noise = (x * 2654435761u ^ y * 2246822519u) * 3266489917u;
            return y < h / 3 ? (x / 97 + y / 61) % 2 ? 0xff2060e0 : 0xfff4f4f0 : y < h * 2 / 3 ? 0xff000000 | (x * 255 / w) << 16 | (y * 255 / h) << 8 | 0x40 : noise ^ noise >> 15;
        };
        for (uint32_t y = 0; y < h; ++y) {
            for (uint32_t x = 0; x < w; ++x) line[x] = pixel(x, y);
            memcpy(plain + uint64_t(y) * row, line, w * 4);
        }
        memset(packed, 0, p.pixels);
        memset(packed + p.pixels, 0x5a, 4096);
        const uint32_t words = compress({plainAt, packedAt, row, p.stride, w, h, 0, times}, packedAt + p.pixels, p.stride, packedAt, p.flagPitch, list);
        const double made = words ? run(words) : -1;
        if (made < 0) return printf("%ux%u: making the compressed picture %s\n", w, h, words ? "STOPPED THE GPU" : "has no list"), 1;
        uint32_t kinds[256] = {}, blocks = (w + 15) / 16 * ((h + 3) / 4), different = 0;
        for (uint32_t y = 0; y < (h + 3) / 4; ++y)
            for (uint32_t x = 0; x < (w + 15) / 16; ++x) ++kinds[packed[y * p.flagStride + x]];      // rows of flags: only their mix counts here
        for (uint32_t k : kinds) different += k != 0;
        printf("%ux%u: compressed in %.0f us, %u of %u flag bytes are 0, %u kinds\n", w, h, made, kinds[0], blocks, different);
        for (const uint32_t turn : {0u, 90u, 270u}) {
            const uint32_t across = turn ? h : w, down = turn ? w : h, out = (across * 4 + 255) & ~255u;
            double took[2];
            for (const bool compressed : {false, true}) {
                memset(back, 0x5a, uint64_t(out) * down);
                const uint32_t n = baldur_gputurn::build({compressed ? packedAt + p.pixels : plainAt, backAt, compressed ? p.stride : row, out, w, h, turn, times,
                                                          compressed ? packedAt : 0, compressed ? p.flagPitch : 0}, list);
                const double us = took[compressed] = n ? run(n) : -1;
                if (us < 0) return printf("%ux%u by %u from %s: %s\n", w, h, turn, compressed ? "compressed" : "plain", n ? "STOPPED THE GPU" : "no list"), 1;
                uint32_t wrong = 0, firstX = 0, firstY = 0, is = 0, was = 0;
                for (uint32_t y = 0; y < down; ++y) {
                    memcpy(got, back + uint64_t(y) * out, across * 4);
                    for (uint32_t x = 0; x < across; ++x) {
                        const uint32_t want = !turn ? pixel(x, y) : turn == 90 ? pixel(w - 1 - y, x) : pixel(y, h - 1 - x);        // PanelTurn.h
                        if (got[x] != want && !wrong++) firstX = x, firstY = y, is = got[x], was = want;
                    }
                }
                if (wrong) ++bad, printf("%ux%u by %u from %s: %u pixels WRONG, the first at %u,%u: %08x instead of %08x\n", w, h, turn, compressed ? "compressed" : "plain", wrong, firstX, firstY, is, was);
            }
            printf("%ux%u by %u: %.0f us from plain, %.0f us from compressed\n", w, h, turn, took[0], took[1]);
        }
    }
    // Never drawn: the flags are 0.
    memset(packed, 0, 4 << 20);
    baldur_packed::Picture p;
    baldur_packed::find(baldur_packed::kBgra, 640, 480, 1ull << 32, p);
    memset(packed + p.pixels, 0x77, p.bytes - p.pixels);
    const uint32_t n = baldur_gputurn::build({packedAt + p.pixels, backAt, p.stride, 2560, 640, 480, 0, times, packedAt, p.flagPitch}, list);
    if (run(n) < 0) return puts("never drawn: STOPPED THE GPU"), 1;
    memcpy(got, back + 2560 * 100, 2560);
    printf("never drawn reads as %08x\n", got[100]);
    puts(bad ? "WRONG" : "all pictures are right");
    return bad != 0;
}

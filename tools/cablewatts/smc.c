// tools/cablewatts/smc.c: what this Mac's sensor chip (AppleSMC) says. It only reads.
//   smc list [PREFIX]           every key that begins so: name, type, size, value
//   smc watch SECONDS KEY...    one line every 0.1 s: the time and the values; -1 where a key has none
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

// The layout that AppleSMC's user client takes; 2 is its one call, data8 says what it is for.
enum { kStruct = 2, kRead = 5, kByNumber = 8, kInfo = 9 };
typedef struct { uint32_t size, type; uint8_t attributes; } Info;
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    Info info;
    uint8_t result, status, data8;
    uint32_t data32;
    uint8_t bytes[32];
} Packet;
static io_connect_t chip;

static int call(const Packet *in, Packet *out)
{
    size_t size = sizeof *out;
    return IOConnectCallStructMethod(chip, kStruct, in, sizeof *in, out, &size) || out->result;
}
static uint32_t code(const char *s) { return (uint32_t)s[0] << 24 | (uint32_t)s[1] << 16 | (uint32_t)s[2] << 8 | (uint32_t)s[3]; }
static int get(uint32_t key, Info *info, uint8_t bytes[32])
{
    Packet in = {.key = key, .data8 = kInfo}, out = {0};
    if (call(&in, &out)) return 0;
    *info = out.info;
    in.info.size = info->size, in.data8 = kRead;
    memset(&out, 0, sizeof out);
    if (call(&in, &out)) return 0;
    memcpy(bytes, out.bytes, 32);
    return 1;
}
static double number(const Info *info, const uint8_t *bytes)
{
    if (info->type == code("flt ")) {
        float f;
        memcpy(&f, bytes, 4);
        return f;
    }
    uint64_t v = 0;
    for (unsigned n = 0; n < info->size && n < 8; n++) v |= (uint64_t)bytes[n] << 8 * n;
    return info->type == code("si16") ? (int16_t)v : info->type == code("si32") ? (int32_t)v : info->type == code("ioft") ? v / 65536.0 : (double)v;
}

static int list(const char *prefix)
{
    Info info;
    uint8_t b[32];
    if (!get(code("#KEY"), &info, b)) return 1;
    const uint32_t many = (uint32_t)b[0] << 24 | (uint32_t)b[1] << 16 | (uint32_t)b[2] << 8 | b[3];
    for (uint32_t n = 0; n < many; n++) {
        const Packet in = {.data8 = kByNumber, .data32 = n};
        Packet out = {0};
        if (call(&in, &out)) continue;
        const char name[5] = {(char)(out.key >> 24), (char)(out.key >> 16), (char)(out.key >> 8), (char)out.key, 0};
        if (strncmp(name, prefix, strlen(prefix)) || !get(out.key, &info, b) || info.size > 8) continue;
        printf("%s %c%c%c%c %u %.4f\n", name, info.type >> 24, info.type >> 16 & 255, info.type >> 8 & 255, info.type & 255, info.size, number(&info, b));
    }
    return 0;
}
static int watch(double seconds, int count, char **keys)
{
    struct timeval t;
    gettimeofday(&t, NULL);
    const double end = t.tv_sec + t.tv_usec / 1e6 + seconds;
    setvbuf(stdout, NULL, _IOLBF, 0);
    for (;; usleep(100000)) {
        gettimeofday(&t, NULL);
        if (t.tv_sec + t.tv_usec / 1e6 >= end) return 0;
        char at[16];
        strftime(at, sizeof at, "%H:%M:%S", localtime(&t.tv_sec));
        printf("%s.%d", at, (int)(t.tv_usec / 100000));
        for (int k = 0; k < count; k++) {
            Info info;
            uint8_t b[32];
            printf(" %.3f", get(code(keys[k]), &info, b) ? number(&info, b) : -1.0);
        }
        puts("");
    }
}

int main(int n, char **a)
{
    const io_service_t service = IOServiceGetMatchingService(0, IOServiceMatching("AppleSMC"));
    if (!service || IOServiceOpen(service, mach_task_self(), 0, &chip)) return puts("no access to AppleSMC"), 1;
    if (n > 1 && !strcmp(a[1], "list")) return list(n > 2 ? a[2] : "");
    for (int k = 3; k < n; k++) if (strlen(a[k]) != 4) return printf("%s: a key has four letters\n", a[k]), 2;
    if (n > 3 && !strcmp(a[1], "watch")) return watch(atof(a[2]), n - 3, a + 3);
    return puts("smc list [PREFIX] | smc watch SECONDS KEY..."), 2;
}

// SPDX-License-Identifier: BSD-2-Clause-Patent
// GpuUse.h: the GPU's time by program.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include "../GpuUse.h"
#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)
static unsigned asked;
static void name(int pid, char *out, int bytes) { ++asked; if (pid != 9) std::snprintf(out, size_t(bytes), "program with a name that is far too long %d", pid); }

int main()
{
    static baldur_gpu_use::Table t;
    char text[1800];
    t.note(178, 2000, 10, name), t.note(1507, 700000, 20, name), t.note(178, 3000, 30, name), t.note(0, 1500, 40, name), t.note(9, 100, 50, name);
    CHECK(t.used == 4 && asked == 3);                      // each program's name once, the kernel's never
    size_t n = t.text(text, sizeof text, 1234567, std::snprintf);
    CHECK(n == std::strlen(text));
    CHECK(!std::strcmp(text, "at 1234 ms: pid ms jobs over-16-ms longest-ms name\n"
                             "1507 700 1 1 700 program with a name that is far \n178 5 2 0 3 program with a name that is far \n"
                             "0 1 1 0 1 kernel, turning pictures\n9 0 1 0 0 ?\n"));
    // Activity Monitor adds up what a program's connections say: only one of them may tell. When it goes, the next one goes on from there.
    const int one = 1, two = 2;
    CHECK(t.told(178, &one) && t.told(178, &one)->us == 5000 && t.told(178, &one)->last_us == 30 && !t.told(178, &two));
    t.forget(178, &two);                                    // it never told
    CHECK(t.told(178, &one) && !t.told(178, &two));
    t.forget(178, &one);
    CHECK(t.told(178, &two) && t.told(178, &two)->us == 5000 && !t.told(178, &one));
    CHECK(!t.told(4711, &one) && !t.told(0, &one));         // no job so far; and the kernel is no program
    t.forget(4711, &one), t.forget(0, &one);
    CHECK(t.busy_us == 706600);
    {
        baldur_gpu_use::Load load = {};
        const uint64_t s = 1000000;
        CHECK(load.percent(100 * s, 25 * s) == 25);         // the first look: since the start
        CHECK(load.percent(102 * s, 26 * s) == 50);         // two seconds, one of them busy
        CHECK(load.percent(102 * s + 500000, 26 * s) == 40);        // too soon for a new span: the same one goes on
        CHECK(load.percent(104 * s, 26 * s) == 0);          // since 102 s
        CHECK(load.percent(105 * s, 28 * s) == 100);        // a job that began earlier is booked at its end: never more than all of it
        CHECK(load.percent(105 * s, 28 * s) == 100 && load.percent(107 * s, 27 * s) == 0);  // a clock or a sum that goes back is no load
    }
    // Two hundred short-lived ones: no time gets lost, the busy ones keep their rows, and the text always fits.
    uint64_t all = 0;
    for (int pid = 2000; pid < 2200; ++pid) t.note(pid, uint64_t(pid), 60, name), all += uint64_t(pid);
    uint64_t sum = t.others.us;
    uint32_t jobs = t.others.jobs;
    bool chrome = false;
    for (const auto &r : t.rows) sum += r.us, jobs += r.jobs, chrome |= r.pid == 1507 && r.us == 700000;
    CHECK(sum == all + 706600 && jobs == 205 && chrome && t.used == t.Rows);
    n = t.text(text, sizeof text, 99, std::snprintf);
    CHECK(n < sizeof text - 200 && std::strstr(text, "all others\n") && !std::strncmp(std::strchr(text, '\n') + 1, "1507 700 ", 9));
    unsigned lines = 0, listed = 0;
    unsigned long long ms = 0;
    for (char *line = std::strtok(text, "\n"); line; line = std::strtok(nullptr, "\n"), ++lines) {
        int pid;
        unsigned long long m;
        unsigned j;
        if (std::sscanf(line, "%d %llu %u", &pid, &m, &j) == 3) ms += m, listed += j;
    }
    CHECK(lines == 1 + t.Shown + 1 && listed == 205 && ms <= sum / 1000 && ms + 22 >= sum / 1000);
    char little[60];                                       // a buffer that is too small ends in a zero, inside it
    std::memset(little, 'x', sizeof little);
    n = t.text(little, sizeof little, 99, std::snprintf);
    CHECK(n == sizeof little - 1 && !little[n]);
    // The driver's rows about long jobs, packed as noteJobTime packs them: word by word what its comment says.
    const auto row = [](volatile uint64_t (&r)[8], uint32_t fence, uint32_t parts, unsigned source, uint64_t us, uint64_t size, int32_t pid, uint32_t level, uint64_t given) {
        r[0] = uint64_t(fence) | uint64_t(parts) << 32 | uint64_t(1) << 40 | uint64_t(0xff) << 44 | uint64_t(source) << 52 | uint64_t(3) << 56;
        r[1] = us, r[2] = size, r[3] = uint64_t(uint32_t(pid)) | uint64_t(2) << 32 | uint64_t(level) << 40, r[4] = 7, r[5] = given, r[6] = us + 1000, r[7] = 1;
    };
    volatile uint64_t rows[4][8] = {};
    row(rows[0], 4000000000u, 3, 2, 12340, 4096, 178, 2, 5000000);
    row(rows[2], 12, 1, 1, 302999, 1 << 20, 99999, 11, 9000000);
    row(rows[3], 13, 1, 2, 8001, 16, 0, 0, 7000000);
    const auto who = [](int pid, char *to, int) { if (pid == 178) std::strcpy(to, "WindowServer"); };
    n = baldur_gpu_use::long_text(text, sizeof text, "longest", rows, 4, true, std::snprintf, who);
    CHECK(n == std::strlen(text) && !std::strcmp(text, "longest: at-ms gpu-ms since-given-ms fence parts bytes level exact pid name\n"
                                                       "9000 302.9 303 12 1 1048576 11 1 99999 ?\n5000 12.3 13 4000000000 3 4096 2 0 178 WindowServer\n"
                                                       "7000 8.0 9 13 1 16 0 0 0 kernel\n"));
    n = baldur_gpu_use::long_text(text, sizeof text, "newest", rows, 4, false, std::snprintf, who);
    CHECK(std::strstr(text, "\n5000 ") < std::strstr(text, "\n7000 ") && std::strstr(text, "\n7000 ") < std::strstr(text, "\n9000 "));
    n = baldur_gpu_use::long_text(little, sizeof little, "longest", rows, 4, true, std::snprintf, who);
    CHECK(n == sizeof little - 1 && !little[n]);
    std::puts("ok");
}

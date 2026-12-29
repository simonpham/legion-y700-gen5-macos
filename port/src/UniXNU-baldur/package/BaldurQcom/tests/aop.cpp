// SPDX-License-Identifier: BSD-2-Clause-Patent
// QcomAop.c on a model of the always-on processor: two drivers speak at once and each line arrives whole and once; one that does not listen costs its line and
// no more; a view that is gone is not used again.
#include "QcomAop.h"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <thread>
#define CHECK(ok) do { if (!(ok)) { std::printf("FAILED line %d: %s\n", __LINE__, #ok); std::exit(1); } } while (0)

namespace {
constexpr uint32_t kUp = 0xffff, kBox = 0x40 / 4;
alignas(8) uint32_t ram[QCOM_AOP_RAM_BYTES / 4], bell[QCOM_AOP_BELL_BYTES / 4];
std::atomic<bool> deaf, over;
std::map<std::string, unsigned> heard;                              // the model's thread writes it, main reads it after that
uint32_t get(unsigned i) { return __atomic_load_n(&ram[i], __ATOMIC_ACQUIRE); }
void put(unsigned i, uint32_t v) { __atomic_store_n(&ram[i], v, __ATOMIC_RELEASE); }
void nap() { std::this_thread::sleep_for(std::chrono::microseconds(20)); }          // a "millisecond"
void aop()
{
    while (!over) {
        std::this_thread::sleep_for(std::chrono::microseconds(5));
        if (deaf) continue;
        if (get(9) == kUp) put(10, kUp), put(3, kUp);                               // our link: acknowledged, and its own
        if (get(11) == kUp) put(12, kUp), put(5, kUp);                              // our channel, the same way
        if (get(kBox) == QCOM_QMP_MESSAGE) {
            char text[QCOM_QMP_MESSAGE + 1] = {};
            for (unsigned i = 0; i < QCOM_QMP_MESSAGE / 4; ++i) { const uint32_t w = get(kBox + 1 + i); std::memcpy(text + 4 * i, &w, 4); std::this_thread::yield(); }
            ++heard[text];
            put(kBox, 0);
        }
    }
}
}

int main()
{
    ram[0] = 0x4d41494c, ram[1] = 1, ram[13] = 0x100, ram[14] = 0x40;
    const QcomAopWay way = {ram, bell, nap};
    deaf = true;
    std::thread model(aop);
    CHECK(qcom_aop_tell(&way, "{nobody listens yet}") == QcomAopNotOpen);
    deaf = false;
    CHECK(qcom_aop_open(&way) == QcomAopTaken && qcom_aop_open(&way) == QcomAopTaken);

    std::atomic<unsigned> taken{0};
    const auto speaker = [&](const char *who) {
        for (unsigned i = 0; i < 400; ++i) {
            char line[64];
            std::snprintf(line, sizeof line, "{class: %s, res: acd, val: %u}", who, i);
            taken += qcom_aop_tell(&way, line) == QcomAopTaken;
        }
    };
    std::thread one(speaker, "gpu"), two(speaker, "image");
    one.join(), two.join();
    CHECK(taken == 800);

    deaf = true;
    CHECK(qcom_aop_tell(&way, "{lost}") == QcomAopNotTaken && !get(kBox));          // the mailbox is clean for the next one
    deaf = false;
    CHECK(qcom_aop_tell(&way, "{after}") == QcomAopTaken);
    CHECK(qcom_aop_tell(&way, std::string(200, 'x').c_str()) == QcomAopNotTaken && qcom_aop_tell(&way, "{still there}") == QcomAopTaken);
    over = true, model.join();
    CHECK(heard.size() == 802 && !heard.count("{lost}"));
    for (const auto &[text, times] : heard) CHECK(times == 1);
    std::puts("aop: 800 lines of two drivers at once, each whole and once");
}

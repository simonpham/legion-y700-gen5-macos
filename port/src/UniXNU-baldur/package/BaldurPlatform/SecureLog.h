// SPDX-License-Identifier: BSD-2-Clause-Patent
// The hypervisor's own log. Gunyah writes down what it refuses and what goes wrong below the system: accesses to memory that is not ours, faults of
// the second stage, bus errors. It lies in memory that a system may read; Android shows it as /proc/tzdbg/hyp_log (Qualcomm's tz_log.c, struct
// hypdbg_t). After a restart it begins anew, so what it says about a stop can only be read while the stop happens (BACKLOG 172).
#pragma once
#include <stdint.h>

namespace baldur_secure {

// hwinfo/live.dts: tz-log@14680720, hyplog-address-offset 0x410, hyplog-size-offset 0x414: two words in the memory the boot programs share.
constexpr uint64_t kShared = 0x14680000;
constexpr uint32_t kSharedBytes = 0x1000, kPlaceAt = 0x720 + 0x410, kBytesAt = 0x720 + 0x414;
// The hypervisor's reserved memory (gunyah_hyp_region). The two words are believed only if they point into it: reading elsewhere can stop the tablet.
constexpr uint64_t kFrom = 0x80000000, kTo = 0x80e00000;
constexpr uint32_t kLeast = 0x400, kMost = 0x40000;
constexpr bool plausible(uint32_t place, uint32_t bytes)
{
    return !(place & 0xfff) && !(bytes & 3) && bytes >= kLeast && bytes <= kMost && place >= kFrom && uint64_t(place) + bytes <= kTo;
}

// Memory: rd(offset), 32 bits.
template <typename Memory> class Log {
public:
    explicit Log(const Memory &memory) : m(memory) {}
    bool open(uint32_t bytes)
    {
        const uint32_t cores = m.rd(4), at = m.rd(8);
        ring = length = 0;
        if (!cores || cores > 16 || (at & 3) || at < 24 || at >= bytes) return false;
        ring = at, length = bytes - at;
        return true;
    }
    // How much it has written since it began; its counter of rounds has 16 bits.
    uint64_t end() const
    {
        const uint32_t now = m.rd(12);
        return length ? uint64_t(now & 0xffff) * length + (now >> 16) % length : 0;
    }
    uint32_t faults() const { return m.rd(20); }            // of the second stage
    // say(line) for each line written since FROM, the last MOST of them. How many.
    template <typename Say> uint32_t tell(uint64_t from, uint32_t most, Say say) const
    {
        const uint64_t to = end();
        if (!length || !most) return 0;
        if (from > to) from = 0;                            // the counter began anew
        if (to - from >= length) from = to - (length - 1);  // overwritten meanwhile
        uint64_t at = to;
        uint32_t lines = 0;
        bool inside = false;
        for (; at > from; --at) {
            const char c = get(at - 1);
            if (ends(c)) inside = false;
            else if (!inside) {
                if (lines == most) break;
                inside = true, ++lines;
            }
        }
        char line[kLine + 1];
        uint32_t n = 0;
        for (lines = 0; at <= to; ++at) {
            const char c = at < to ? get(at) : 0;
            if (!ends(c)) {
                line[n++] = c < 32 || c > 126 ? '.' : c;
                if (n < kLine) continue;
            }
            if (!n) continue;
            line[n] = 0, n = 0, ++lines;
            say(static_cast<const char *>(line));
        }
        return lines;
    }
    static constexpr uint32_t kLine = 200;                  // a longer one goes on in the next
private:
    static bool ends(char c) { return !c || c == '\n' || c == '\r'; }
    char get(uint64_t n) const
    {
        const uint32_t at = ring + uint32_t(n % length);
        return char(m.rd(at & ~3u) >> at % 4 * 8);
    }
    const Memory &m;
    uint32_t ring = 0, length = 0;
};

}  // namespace baldur_secure

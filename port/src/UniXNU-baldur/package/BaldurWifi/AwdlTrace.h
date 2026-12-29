// SPDX-License-Identifier: BSD-2-Clause-Patent
// The last lines about AirDrop's radio, for debug.baldur_awdl_log. The kernel log holds 512 KiB for every driver, gives AirDrop 400 lines of it, and is read after a
// restart; this is read while macOS runs. Memory and lock are the owner's. A line that does not fit pushes the oldest ones out, whole.
#pragma once
#include <stdint.h>

struct AwdlTrace {
    char *bytes;
    uint32_t size, begin, used;

    void put(const char *line)
    {
        uint32_t length = 0;
        while (line[length]) ++length;
        if (!bytes || length + 1 > size) return;
        while (used + length + 1 > size) dropLine();
        for (uint32_t i = 0; i <= length; ++i) bytes[(begin + used + i) % size] = i < length ? line[i] : '\n';
        used += length + 1;
    }

    // The newest whole lines that fit with a closing 0. How many bytes they are, without it.
    uint32_t copy(char *out, uint32_t room) const
    {
        if (!room) return 0;
        uint32_t skip = 0;
        while (used - skip > room - 1) {
            while (bytes[(begin + skip) % size] != '\n') ++skip;
            ++skip;
        }
        for (uint32_t i = skip; i < used; ++i) out[i - skip] = bytes[(begin + i) % size];
        out[used - skip] = 0;
        return used - skip;
    }

private:
    void dropLine()
    {
        uint32_t length = 0;
        while (bytes[(begin + length) % size] != '\n') ++length;
        begin = (begin + length + 1) % size;
        used -= length + 1;
    }
};

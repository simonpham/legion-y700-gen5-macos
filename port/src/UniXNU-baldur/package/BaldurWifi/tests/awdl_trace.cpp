// SPDX-License-Identifier: BSD-2-Clause-Patent
// The ring of AirDrop's lines: the newest stay, whole and in order, in the ring and in a small reader's room.
#include "../AwdlTrace.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <string>

int main()
{
    char bytes[64], out[128];
    AwdlTrace none = {nullptr, 0, 0, 0};
    none.put("nothing");
    assert(none.copy(out, sizeof out) == 0 && !out[0]);

    AwdlTrace trace = {bytes, sizeof bytes, 0, 0};
    std::string all;
    for (unsigned i = 0; i < 5000; ++i) {
        const std::string line = "line " + std::to_string(i) + std::string(i % 23, 'x');
        trace.put(line.c_str());
        all += line + "\n";
        for (const uint32_t room : {1u, 2u, 17u, 40u, 64u, 65u, 128u}) {
            memset(out, '#', sizeof out);
            const uint32_t length = trace.copy(out, room);
            assert(length < room && !out[length] && strlen(out) == length);
            assert(all.compare(all.size() - length, length, out) == 0);                     // the end of everything said
            assert(length == all.size() || all[all.size() - length - 1] == '\n');           // from a line's start
            const size_t next = all.rfind('\n', all.size() - length - 2) + 1;               // one line more would not have fitted
            if (length < all.size()) assert(all.size() - next > (room - 1 < sizeof bytes ? room - 1 : sizeof bytes));
        }
    }
    trace.put(std::string(64, 'y').c_str());                                                // longer than the ring: left out
    trace.copy(out, sizeof out);
    assert(!strchr(out, 'y'));
    puts("AirDrop's trace: the newest lines, whole, in order");
}

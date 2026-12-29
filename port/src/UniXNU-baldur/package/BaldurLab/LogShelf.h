// SPDX-License-Identifier: BSD-2-Clause-Patent
// The logs of the runs before this one. The log has one window on UFS and every start of macOS writes it anew; the run before is only in memory then
// (BootLog.c boot_log_prev) and gone with the next restart. So each start puts that copy on a shelf at the end of the export region: the last
// kLogShelves runs stay. tools/pull-earlier-logs.py reads them from Android.
// A shelf is one block with its head, then the copy. The head is emptied first and written last: a start that ends in between leaves no half log.
#pragma once
#include <stdint.h>
#include <string.h>

constexpr uint32_t kLogShelves = 4, kLogShelfBlocks = 1344, kLogShelfBlock = 4096;      // a copy has 1297 blocks (BootLog.c: 64 slots, 1 MiB of messages)
constexpr uint32_t kLogShelvesBlocks = kLogShelves * kLogShelfBlocks;
struct LogShelfHead {
    char magic[8];              // "BDOLD001"
    uint32_t number, bytes;     // counts up over all runs: the highest is the newest; of the copy
};

// store: read(block, blocks, to), write(block, blocks, from), sync(), all true if it worked; blocks count from the first shelf. scratch: one block.
// The number the log got, or 0: it does not fit, or the storage refused.
template <class Store> uint32_t shelveLog(Store &store, const void *log, uint32_t bytes, void *scratch)
{
    const uint32_t blocks = (bytes + kLogShelfBlock - 1) / kLogShelfBlock;
    if (!log || !bytes || blocks >= kLogShelfBlocks) return 0;
    LogShelfHead *head = static_cast<LogShelfHead *>(scratch);
    uint32_t newest = 0, oldest = ~0u, shelf = 0;
    for (uint32_t i = 0; i < kLogShelves; ++i) {
        if (!store.read(i * kLogShelfBlocks, 1, scratch)) return 0;
        const uint32_t number = memcmp(head->magic, "BDOLD001", 8) ? 0 : head->number;  // 0: free
        if (number > newest) newest = number;
        if (number < oldest) oldest = number, shelf = i;
    }
    const uint32_t first = shelf * kLogShelfBlocks;
    memset(scratch, 0, kLogShelfBlock);
    if (!store.write(first, 1, scratch) || !store.sync() || !store.write(first + 1, blocks, log) || !store.sync()) return 0;
    memcpy(head->magic, "BDOLD001", 8);
    head->number = newest + 1, head->bytes = bytes;
    return store.write(first, 1, scratch) && store.sync() ? newest + 1 : 0;
}

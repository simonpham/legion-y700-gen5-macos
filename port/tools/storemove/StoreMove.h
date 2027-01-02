// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
// The changes to the user's volume (RamBlock/PersistOverlay.h: header, bitmap, pages), carried from one pinned file into another, larger one.
//
// The old store is only read. The new one has no valid header until all of it lies on the flash and was read back and compared, so whatever
// interrupts the move, the old macOS starts as before and the new one finds nothing and says so. Page i stays page i: the new seed is the old one
// with a larger size (tools/grow-seed.py), so what no page of the store covers is the same in both.
//
// A new store that has a header already is somebody's volume: a finished move, and perhaps days of work after it. It is left alone (InUse).
//
// From, To: bool read(uint64_t block, uint32_t count, void *); To also: bool write(uint64_t block, uint32_t count, const void *); bool sync();
// (4096-byte blocks, counted from the start of the store; read must come from the flash, not from a cache).
#include "PersistOverlay.h"

namespace storemove {
using persist::kBlock;
constexpr uint32_t kRun = 1024;                                   // blocks in one transfer: 4 MiB

enum class Result { Moved, Smaller, InUse, OldStore, OldBitmap, ReadOld, WriteNew, ReadNew, Differs };
inline const char *name (Result r)
{
  switch (r) {
    case Result::Moved: return "moved";
    case Result::Smaller: return "the new volume is smaller than the old one";
    case Result::InUse: return "the new store holds a volume already, which would be lost";
    case Result::OldStore: return "the old store has no valid header for that seed and size";
    case Result::OldBitmap: return "the old store's bitmap names pages beyond its end";
    case Result::ReadOld: return "reading the old store failed";
    case Result::WriteNew: return "writing the new store failed";
    case Result::ReadNew: return "reading the new store back failed";
    case Result::Differs: return "the new store reads back differently";
  }
  return "?";
}

struct Counts { uint64_t pages = 0, runs = 0; uint32_t generation = 0; };

// The next run of present pages at or after `at`, at most kRun long: false at the end.
inline bool nextRun (const uint8_t *bitmap, uint64_t pages, uint64_t &at, uint32_t &count)
{
  auto has = [&] (uint64_t i) { return bitmap[i >> 3] >> (i & 7) & 1; };
  while (at < pages && !has (at)) at += (at & 7) == 0 && !bitmap[at >> 3] ? 8 : 1;
  if (at >= pages) return false;
  for (count = 1; count < kRun && at + count < pages && has (at + count);) ++count;
  return true;
}

// bitmap: bitmapBlocks(newPages) blocks; one, two: kRun blocks each. `tell(done, all)` is called now and then.
template <class From, class To, class Tell>
Result move (From &from, uint64_t oldPages, const uint8_t oldSeed[32], To &to, uint64_t newPages, const uint8_t newSeed[32], uint8_t *bitmap, uint8_t *one,
             uint8_t *two, Counts &counts, Tell tell)
{
  counts = {};
  if (!oldPages || newPages < oldPages) return Result::Smaller;
  const uint64_t oldMap = persist::bitmapBlocks (oldPages), newMap = persist::bitmapBlocks (newPages);
  if (!from.read (0, 1, one)) return Result::ReadOld;
  uint64_t generation = 0;
  if (persist::checkHeader (one, oldPages, oldSeed, &generation)) return Result::OldStore;
  counts.generation = uint32_t (generation);

  memset (bitmap, 0, newMap * kBlock);
  for (uint64_t b = 0; b < oldMap; ++b) if (!from.read (1 + b, 1, bitmap + b * kBlock)) return Result::ReadOld;
  for (uint64_t i = oldPages; i < oldMap * 8 * kBlock; ++i) if (bitmap[i >> 3] >> (i & 7) & 1) return Result::OldBitmap;
  uint64_t all = 0;
  for (uint64_t i = 0; i < newMap * kBlock; ++i) all += uint64_t (__builtin_popcount (bitmap[i]));

  if (!to.read (0, 1, two)) return Result::ReadNew;
  if (!memcmp (two, "SHNGDATA", 8)) return Result::InUse;
  uint64_t at = 0; uint32_t n = 0;
  for (; nextRun (bitmap, oldPages, at, n); at += n) {
    if (!from.read (persist::pageBlock (oldPages, at), n, one)) return Result::ReadOld;
    if (!to.write (persist::pageBlock (newPages, at), n, one)) return Result::WriteNew;
    counts.pages += n; ++counts.runs; tell (counts.pages, all * 2);
  }
  for (uint64_t b = 0; b < newMap; ++b) if (!to.write (1 + b, 1, bitmap + b * kBlock)) return Result::WriteNew;
  if (!to.sync ()) return Result::WriteNew;

  // Both from the flash once more: the pages, then the bitmap.
  uint64_t seen = 0;
  for (at = 0; nextRun (bitmap, oldPages, at, n); at += n) {
    if (!from.read (persist::pageBlock (oldPages, at), n, one)) return Result::ReadOld;
    if (!to.read (persist::pageBlock (newPages, at), n, two)) return Result::ReadNew;
    if (memcmp (one, two, uint64_t (n) * kBlock)) return Result::Differs;
    seen += n; tell (all + seen, all * 2);
  }
  for (uint64_t b = 0; b < newMap; ++b) {
    if (!to.read (1 + b, 1, two)) return Result::ReadNew;
    if (memcmp (bitmap + b * kBlock, two, kBlock)) return Result::Differs;
  }
  persist::encodeHeader (one, newPages, newSeed, generation);
  if (!to.write (0, 1, one) || !to.sync ()) return Result::WriteNew;
  if (!to.read (0, 1, two)) return Result::ReadNew;
  return memcmp (one, two, kBlock) ? Result::Differs : Result::Moved;
}
}  // namespace storemove

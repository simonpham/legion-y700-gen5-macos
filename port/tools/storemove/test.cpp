// SPDX-License-Identifier: BSD-2-Clause-Patent
// StoreMove.h against stores in memory: every page, an interruption at every write, a flash that loses or changes something, stores that are not what was said.
// clang++ -std=c++20 -O1 -fsanitize=address,undefined -I<UniXNU>/drivers/RamBlock tools/storemove/test.cpp
#include "StoreMove.h"
#include <cstdio>
#include <cstdlib>
#include <map>
#include <random>
#include <vector>
using namespace storemove;
#define CHECK(x) do { if (!(x)) { printf("line %d: %s\n", __LINE__, #x); exit(1); } } while (0)

struct Flash {
  std::map<uint64_t, std::vector<uint8_t>> blocks;                // what was never written reads as 0xee: an old file's rest
  int writesLeft = -1, lie = -1, writes = 0; bool cut = false;
  bool read (uint64_t at, uint32_t n, void *to) const {
    for (uint32_t i = 0; i < n; ++i) {
      auto f = blocks.find (at + i); uint8_t *p = static_cast<uint8_t *> (to) + uint64_t (i) * kBlock;
      if (f == blocks.end ()) memset (p, 0xee, kBlock); else memcpy (p, f->second.data (), kBlock);
    }
    return true;
  }
  bool write (uint64_t at, uint32_t n, const void *from) {
    for (uint32_t i = 0; i < n; ++i) {
      if (!writesLeft) { cut = true; return false; }
      if (writesLeft > 0) --writesLeft;
      const uint8_t *p = static_cast<const uint8_t *> (from) + uint64_t (i) * kBlock;
      std::vector<uint8_t> block (p, p + kBlock);
      if (writes++ == lie) block[77] ^= 4;
      blocks[at + i] = block;
    }
    return true;
  }
  bool sync () { return !cut; }
};

int main ()
{
  const uint64_t oldPages = 40000, newPages = 150000;             // two and five blocks of bitmap
  uint8_t oldSeed[32], newSeed[32]; for (int i = 0; i < 32; ++i) { oldSeed[i] = uint8_t (i); newSeed[i] = uint8_t (200 - i); }
  const uint64_t oldMap = persist::bitmapBlocks (oldPages), newMap = persist::bitmapBlocks (newPages);
  CHECK (oldMap == 2 && newMap == 5);
  std::mt19937 dice (7); Flash old;
  std::vector<uint8_t> bits (oldMap * kBlock), seen (newMap * kBlock), bitmap (newMap * kBlock), one (kRun * kBlock), two (kRun * kBlock);
  {                                                               // the old store as the kernel makes it
    persist::Overlay o; CHECK (o.open (old, oldPages, oldSeed, false, bits.data (), true) == persist::Open::Fresh);
  }
  persist::Overlay live; CHECK (live.open (old, oldPages, oldSeed, false, bits.data ()) == persist::Open::Resumed);
  std::map<uint64_t, std::vector<uint8_t>> truth;
  auto put = [&] (uint64_t first, uint32_t n) {
    std::vector<uint8_t> data (uint64_t (n) * kBlock); for (auto &b : data) b = uint8_t (dice ());
    CHECK (live.writeRun (old, first, n, data.data ()));
    for (uint32_t i = 0; i < n; ++i) truth[first + i] = {data.begin () + i * kBlock, data.begin () + (i + 1) * kBlock};
  };
  put (0, 3); put (5, 1); put (7, 9); put (1000, 1500); put (32760, 20); put (oldPages - 1, 1); for (int i = 0; i < 60; ++i) put (dice () % (oldPages - 8), 1 + dice () % 8);
  const Flash before = old; Counts counts; auto quiet = [] (uint64_t done, uint64_t all) { CHECK (done <= all); };
  auto go = [&] (Flash &to, uint64_t pages = newPages) { return move (old, oldPages, oldSeed, to, pages, newSeed, bitmap.data (), one.data (), two.data (), counts, quiet); };
  auto resumes = [&] (Flash &to) { persist::Overlay o; return o.open (to, newPages, newSeed, true, seen.data ()) == persist::Open::Resumed; };

  Flash fresh; CHECK (go (fresh) == Result::Moved); const int all = fresh.writes;
  CHECK (counts.pages == truth.size () && counts.generation == live.generation && counts.runs > 5);
  persist::Overlay moved; CHECK (moved.open (fresh, newPages, newSeed, false, seen.data ()) == persist::Open::Resumed);
  CHECK (moved.present == truth.size ());
  uint64_t found = 0; std::vector<uint8_t> page (kBlock);
  for (auto &[i, data] : truth) { CHECK (moved.has (i)); CHECK (fresh.read (persist::pageBlock (newPages, i), 1, page.data ())); CHECK (page == data); ++found; }
  CHECK (found == moved.present && old.blocks == before.blocks);  // nothing more, nothing less, and the old one is as it was
  for (uint64_t i = 0; i < newPages; ++i) CHECK (moved.has (i) == (truth.count (i) == 1));
  const Flash untouchedMove = fresh;
  CHECK (moved.writeRun (fresh, newPages - 2, 2, one.data ()));   // the new room can be used

  Flash same; CHECK (move (old, oldPages, oldSeed, same, oldPages, newSeed, bitmap.data (), one.data (), two.data (), counts, quiet) == Result::Moved);

  // A store that is there already, moved and then written to, or of anybody else: nothing in it is touched.
  for (int kind = 0; kind < 3; ++kind) {
    Flash used = fresh; if (kind) persist::encodeHeader (used.blocks[0].data (), newPages, kind == 1 ? oldSeed : newSeed, 5); if (kind == 2) used.blocks[0][60] ^= 1;
    const auto as = used.blocks; CHECK (go (used) == Result::InUse && used.blocks == as);
  }

  // Cut off at every write: never a header that would be taken, and the next try finishes it.
  int cuts = 0;
  for (int n = 0; n < all; n += n < 40 || n > all - 60 ? 1 : 37, ++cuts) {
    Flash part; part.writesLeft = n; CHECK (go (part) == Result::WriteNew); CHECK (!resumes (part));
    if (n % 5 == 0) { part.writesLeft = -1; part.cut = false; CHECK (go (part) == Result::Moved && resumes (part) && part.blocks == untouchedMove.blocks); }
  }
  CHECK (cuts > 90);
  // One wrong bit anywhere on the new flash: found, and no header.
  for (int n : {0, 1, 500, 1400, all - 5, all - 4}) { Flash bad; bad.lie = n; CHECK (go (bad) == Result::Differs); CHECK (!resumes (bad)); }

  // Not what was said.
  Flash untouched; CHECK (go (untouched, oldPages - 1) == Result::Smaller && untouched.blocks.empty ());
  CHECK (move (old, oldPages + 1, oldSeed, untouched, newPages, newSeed, bitmap.data (), one.data (), two.data (), counts, quiet) == Result::OldStore);
  CHECK (move (old, oldPages, newSeed, untouched, newPages, newSeed, bitmap.data (), one.data (), two.data (), counts, quiet) == Result::OldStore);
  Flash blank; CHECK (move (blank, oldPages, oldSeed, untouched, newPages, newSeed, bitmap.data (), one.data (), two.data (), counts, quiet) == Result::OldStore);
  Flash odd = old; odd.blocks[1 + oldMap - 1][kBlock - 1] |= 0x80;
  CHECK (move (odd, oldPages, oldSeed, untouched, newPages, newSeed, bitmap.data (), one.data (), two.data (), counts, quiet) == Result::OldBitmap);
  CHECK (untouched.blocks.empty ());
  printf ("storemove: ok, %zu pages moved, %d interruptions\n", truth.size (), cuts);
}

// SPDX-License-Identifier: BSD-2-Clause-Patent
// storemove (Android, root): carries the changes to the user's macOS volume from one pinned file into another, larger one. See StoreMove.h.
//
//   storemove BLOCKDEV  OLDFILE OLDSTORE OLDPAGES OLDSEED  NEWFILE NEWSTORE NEWPAGES NEWSEED
//
// BLOCKDEV: /dev/block/by-name/userdata. …STORE: where the store begins in the file, in bytes, and …PAGES: pages of the volume (tools/places.py).
// …SEED: 64 hex digits, tools/grow-seed.py says both. The old file is opened for reading only. Exit code 0 only when every page was read back.
//
// Build: tools/storemove/build.sh
#include "../pinned.h"
#include "StoreMove.h"

#ifndef PINNED_HOST
extern "C" void *memcpy (void *to, const void *from, size_t n)
{
  unsigned char *t = static_cast<unsigned char *> (to); const unsigned char *f = static_cast<const unsigned char *> (from);
  for (; n >= 8; n -= 8, t += 8, f += 8) { u64 v; __builtin_memcpy_inline (&v, f, 8); __builtin_memcpy_inline (t, &v, 8); }
  while (n--) *t++ = *f++;
  return to;
}
extern "C" void *memset (void *to, int value, size_t n) { volatile unsigned char *t = static_cast<unsigned char *> (to); while (n--) *t++ = (unsigned char) value; return to; }
extern "C" int memcmp (const void *a, const void *b, size_t n)
{
  const unsigned char *x = static_cast<const unsigned char *> (a), *y = static_cast<const unsigned char *> (b);
  for (; n; --n, ++x, ++y) if (*x != *y) return *x - *y;
  return 0;
}
#endif

#define O_DIRECT 0200000                                            // arm64: to and from the flash, past the cache
constexpr u64 kBlock = persist::kBlock, kMostPages = 1UL << 28;     // 1 TiB, as the kernel's packed seed

struct Pinned {
  struct { u64 logical, physical, length; } part[8192];
  u32 parts = 0; u64 size = 0, store = 0, blocks = 0; s64 fd = -1;

  void open (const char *path, const char *device, u64 at, u64 storeBlocks, bool write)
  {
    next = 0; size = load_extents (path);
    for (u32 i = 0; i < next; ++i) { part[i].logical = ext[i].logical; part[i].physical = ext[i].physical; part[i].length = ext[i].length; }
    parts = next; store = at; blocks = storeBlocks;
    if (at & (kBlock - 1) || at > size || blocks > (size - at) / kBlock) die ("the store does not lie in the file", (s64) at);
    fd = sys (SYS_openat, AT_FDCWD, (s64) device, (write ? O_RDWR : O_RDONLY) | O_DIRECT, 0);
    if (fd < 0) die ("open the flash", fd);
    u64 whole = 0; s64 rc = sys (SYS_ioctl, fd, BLKGETSIZE64, (s64) &whole, 0);
    if (rc < 0) die ("BLKGETSIZE64", rc);
    for (u32 i = 0; i < parts; ++i) if (part[i].physical > whole || part[i].length > whole - part[i].physical) die ("a piece of the file beyond the flash", (s64) i);
  }
  bool each (u64 block, u32 count, unsigned char *data, bool write)
  {
    if (block > blocks || count > blocks - block) return false;
    u64 at = store + block * kBlock, left = (u64) count * kBlock;
    for (u32 i = 0; i < parts && left; ++i) {
      if (at >= part[i].logical + part[i].length) continue;
      const u64 off = at - part[i].logical; u64 n = part[i].length - off; if (n > left) n = left;
      for (u64 done = 0; done < n;) {
        const s64 rc = sys (write ? SYS_pwrite64 : SYS_pread64, fd, (s64) (data + done), (s64) (n - done), (s64) (part[i].physical + off + done));
        if (rc <= 0 || rc & (s64) (kBlock - 1)) return false;
        done += (u64) rc;
      }
      at += n; data += n; left -= n;
    }
    return !left;
  }
  bool read (u64 block, u32 count, void *to) { return each (block, count, static_cast<unsigned char *> (to), false); }
  bool write (u64 block, u32 count, const void *from) { return each (block, count, static_cast<unsigned char *> (const_cast<void *> (from)), true); }
  bool sync () { return sys (SYS_fsync, fd, 0, 0, 0) >= 0; }
  // No block of this store belongs to the other file: the new one may never be written over the old one.
  bool apart (const Pinned &other) const
  {
    for (u32 i = 0; i < parts; ++i) for (u32 k = 0; k < other.parts; ++k)
      if (part[i].physical < other.part[k].physical + other.part[k].length && other.part[k].physical < part[i].physical + part[i].length) return false;
    return true;
  }
};

static bool seedOf (const char *text, uint8_t seed[32])
{
  for (int i = 0; i < 64; ++i) {
    const char c = text[i]; const int v = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
    if (v < 0) return false;
    seed[i / 2] = (uint8_t) (i & 1 ? seed[i / 2] | v : v << 4);
  }
  return !text[64];
}
static void number (u64 v) { char b[24]; int i = 23; b[i] = 0; do { b[--i] = (char) ('0' + v % 10); v /= 10; } while (v); out (&b[i]); }

static Pinned before, after;
static uint8_t bitmap[(kMostPages / (8 * kBlock)) * kBlock] __attribute__ ((aligned (4096)));
static uint8_t one[storemove::kRun * kBlock] __attribute__ ((aligned (4096))), two[storemove::kRun * kBlock] __attribute__ ((aligned (4096)));

static int run (int argc, char **argv)
{
  if (argc != 10) { err ("usage: storemove BLOCKDEV OLDFILE OLDSTORE OLDPAGES OLDSEED NEWFILE NEWSTORE NEWPAGES NEWSEED\n"); return 2; }
  const u64 oldPages = parse (argv[4]), newPages = parse (argv[8]); uint8_t oldSeed[32], newSeed[32];
  if (!oldPages || oldPages > kMostPages || newPages > kMostPages) die ("pages", (s64) newPages);
  if (!seedOf (argv[5], oldSeed) || !seedOf (argv[9], newSeed)) die ("a seed's sum is 64 hex digits", 0);
  before.open (argv[2], argv[1], parse (argv[3]), persist::windowBlocks (oldPages), false);
  after.open (argv[6], argv[1], parse (argv[7]), persist::windowBlocks (newPages), true);
  if (!before.apart (after)) die ("both files have a place in common", 0);

  storemove::Counts counts; u64 told = 0;
  const auto r = storemove::move (before, oldPages, oldSeed, after, newPages, newSeed, bitmap, one, two, counts, [&] (u64 done, u64 all) {
    if (done * 20 / (all ? all : 1) != told) { told = done * 20 / (all ? all : 1); number (told * 5); out (" %\n"); }
  });
  out (storemove::name (r)); out (": "); number (counts.pages); out (" pages in "); number (counts.runs); out (" runs, generation "); number (counts.generation); out ("\n");
  return r == storemove::Result::Moved ? 0 : 1;
}

#ifdef PINNED_HOST
int main (int argc, char **argv) { return run (argc, argv); }
#else
extern "C" __attribute__ ((naked, noreturn)) void _start () { __asm__ volatile ("ldr x0, [sp]\nadd x1, sp, #8\nbl entry\n"); }
extern "C" __attribute__ ((used, noreturn)) void entry (long argc, char **argv) { sys (SYS_exit, run ((int) argc, argv), 0, 0, 0); __builtin_unreachable (); }
#endif

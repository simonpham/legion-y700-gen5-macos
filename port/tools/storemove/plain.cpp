// SPDX-License-Identifier: BSD-2-Clause-Patent
// The same move as storemove.cpp between two ordinary files, for rehearse.py on the Mac.
// plain OLDFILE OLDSTORE OLDPAGES OLDSEED NEWFILE NEWSTORE NEWPAGES NEWSEED
#include "StoreMove.h"
#include <cstdio>
#include <cstdlib>
#include <fcntl.h>
#include <unistd.h>
#include <vector>

struct File {
  int fd; off_t store;
  bool read (uint64_t block, uint32_t n, void *to) { const ssize_t want = ssize_t (n) * persist::kBlock; return pread (fd, to, size_t (want), store + off_t (block * persist::kBlock)) == want; }
  bool write (uint64_t block, uint32_t n, const void *from) { const ssize_t want = ssize_t (n) * persist::kBlock; return pwrite (fd, from, size_t (want), store + off_t (block * persist::kBlock)) == want; }
  bool sync () { return !fsync (fd); }
};
static void seed (const char *text, uint8_t to[32]) { for (int i = 0; i < 32; ++i) { unsigned v = 0; sscanf (text + 2 * i, "%2x", &v); to[i] = uint8_t (v); } }

int main (int argc, char **argv)
{
  if (argc != 9) return 2;
  uint8_t a[32], b[32]; seed (argv[4], a); seed (argv[8], b);
  File from {open (argv[1], O_RDONLY), atoll (argv[2])}, to {open (argv[5], O_RDWR), atoll (argv[6])};
  if (from.fd < 0 || to.fd < 0) return 2;
  const uint64_t newPages = strtoull (argv[7], nullptr, 10);
  std::vector<uint8_t> bitmap (persist::bitmapBlocks (newPages) * persist::kBlock), one (storemove::kRun * persist::kBlock), two (one.size ());
  storemove::Counts counts;
  const auto r = storemove::move (from, strtoull (argv[3], nullptr, 10), a, to, newPages, b, bitmap.data (), one.data (), two.data (), counts, [] (uint64_t, uint64_t) {});
  printf ("%s: %llu pages in %llu runs\n", storemove::name (r), (unsigned long long) counts.pages, (unsigned long long) counts.runs);
  return r == storemove::Result::Moved ? 0 : 1;
}

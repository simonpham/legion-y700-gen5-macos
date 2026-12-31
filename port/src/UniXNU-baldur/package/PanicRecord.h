// SPDX-License-Identifier: BSD-2-Clause-Patent
// The way a panic's messages go to the medium (BootLog.c). The restart, or a bus that stands still, can end it at any moment, and what counts is the end: the
// panic, what the drivers did last, the messages before it. So the newest piece goes first, then the header that makes it readable, then the rest from new to
// old. Oldest first lost the end of log 37 (28 December 2026): 384 of 512 KB were through when the chip restarted. Older pieces that are missing leave the
// text of the writer's ring in their place; the times in it tell.
#pragma once
#include <stdint.h>

enum { PanicBlock = 4096, PanicPiece = 32 };             // blocks: 128 KB, the drivers' record (40 KB) and some thousand lines

struct panic_medium {
  int (*write)(uint64_t first, uint32_t blocks, const void *from);
  int (*sync)(void);
};

// TEXT is BYTES long and starts at block FIRST; HEADER is one block and goes to block 0.
static inline void panic_record(const struct panic_medium *m, const uint8_t *text, uint32_t bytes, uint32_t first, const void *header) {
  uint32_t left = (bytes + PanicBlock - 1) / PanicBlock, named = 0;
  do {
    const uint32_t n = left < PanicPiece ? left : PanicPiece;
    left -= n;
    if (n) m->write(first + left, n, text + (uint64_t)left * PanicBlock);
    if (!named) { m->write(0, 1, header); m->sync(); named = 1; }
  } while (left);
  m->sync();
}

// Before anything else is asked that may stand still itself (registers of a chip that hangs, the stacks of cores that go on): only the newest piece and the
// header. panic_record follows with all of it; until then this is what a restart leaves. TEXT may only grow in between, what is there must not move.
static inline void panic_record_first(const struct panic_medium *m, const uint8_t *text, uint32_t bytes, uint32_t first, const void *header) {
  const uint32_t all = (bytes + PanicBlock - 1) / PanicBlock, n = all < PanicPiece ? all : PanicPiece;
  if (n) m->write(first + all - n, n, text + (uint64_t)(all - n) * PanicBlock);
  m->write(0, 1, header);
  m->sync();
}

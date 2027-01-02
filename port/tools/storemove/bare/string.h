/* What PersistOverlay.h and StoreMove.h need of <string.h>, for a program without a libc: storemove.cpp has them. */
#pragma once
#include <stddef.h>
extern "C" void *memcpy (void *, const void *, size_t);
extern "C" void *memset (void *, int, size_t);
extern "C" int memcmp (const void *, const void *, size_t);

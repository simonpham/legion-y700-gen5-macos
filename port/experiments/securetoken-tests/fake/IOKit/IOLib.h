#pragma once
#include <IOKit/IOService.h>
void *IOMallocData(size_t n);
void IOFreeData(void *p, size_t n);
void IOLog(const char *format, ...) __attribute__((format(printf, 1, 2)));
struct IOLock { bool held = false; };
inline IOLock *IOLockAlloc() { return new IOLock; }
inline void IOLockLock(IOLock *l) { assert(!l->held); l->held = true; }
inline void IOLockUnlock(IOLock *l) { assert(l->held); l->held = false; }

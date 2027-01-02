#pragma once
#include <sys/vnode.h>
struct uio { int64_t offset; char *to; size_t left; };
using uio_t = uio *;
#define CAST_USER_ADDR_T(p) ((uint64_t)(uintptr_t)(p))
inline uio_t uio_create(int n, int64_t offset, int, int way) { assert(n == 1 && way == UIO_READ); return new uio{offset, nullptr, 0}; }
inline int uio_addiov(uio_t u, uint64_t at, size_t n) { u->to = (char *)(uintptr_t)at; u->left = n; return 0; }
inline int64_t uio_resid(uio_t u) { return (int64_t)u->left; }
inline int64_t uio_offset(uio_t u) { return u->offset; }
inline void uio_free(uio_t u) { delete u; }

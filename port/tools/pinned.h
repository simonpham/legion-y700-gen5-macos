/*
 * What pinfile.c and storemove/storemove.cpp share: system calls without a libc (Android, aarch64) and the list of a pinned F2FS file's places.
 */
#pragma once
typedef unsigned long u64;
typedef unsigned int u32;
typedef long s64;

#define SYS_ioctl 29
#define SYS_fallocate 47
#define SYS_openat 56
#define SYS_close 57
#define SYS_read 63
#define SYS_write 64
#define SYS_pread64 67
#define SYS_pwrite64 68
#define SYS_fsync 82
#define SYS_exit 93
#define AT_FDCWD -100
#define O_RDONLY 0
#define O_RDWR 2
#define O_CREAT 0100
#define O_EXCL 0200
#define F2FS_IOC_SET_PIN_FILE 0x4004f50dUL
#define FS_IOC_FIEMAP 0xc020660bUL
#define FIEMAP_FLAG_SYNC 1
#define FIEMAP_EXTENT_LAST 1
#define BLKGETSIZE64 0x80081272UL
#define O_WRONLY 1

#ifdef PINNED_HOST
#include "pinned-host.h"		/* tests on a Mac: the same calls, answered by files */
#else
static s64 sys(s64 n, s64 a, s64 b, s64 c, s64 d)
{
	register s64 x8 __asm__("x8") = n;
	register s64 x0 __asm__("x0") = a;
	register s64 x1 __asm__("x1") = b;
	register s64 x2 __asm__("x2") = c;
	register s64 x3 __asm__("x3") = d;
	__asm__ volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory");
	return x0;
}
#endif

static u64 slen(const char *s) { u64 n = 0; while (s[n]) n++; return n; }
static void out(const char *s) { sys(SYS_write, 1, (s64)s, (s64)slen(s), 0); }
static void err(const char *s) { sys(SYS_write, 2, (s64)s, (s64)slen(s), 0); }
static void die(const char *s, s64 rc)
{
	char b[24]; int i = 23; u64 v = (u64)(rc < 0 ? -rc : rc);
	b[i] = 0;
	do { b[--i] = '0' + v % 10; v /= 10; } while (v);
	err(s); err(": errno "); err(&b[i]); err("\n");
	sys(SYS_exit, 1, 0, 0, 0);
}
/* These numbers are places on the flash: what is not one from its first to its last letter ends the program. */
static u64 parse(const char *s)
{
	u64 v = 0; const char *at = s;
	while (*at >= '0' && *at <= '9' && at - s < 19) v = v * 10 + (u64)(*at++ - '0');
	if (at == s || *at) { err("not a number: \""); err(s); die("\"", 22); }
	return v;
}
static int eq(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return *a == *b; }

struct fiemap_extent { u64 fe_logical, fe_physical, fe_length, fe_reserved64[2]; u32 fe_flags, fe_reserved[3]; };
struct fiemap { u64 fm_start, fm_length; u32 fm_flags, fm_mapped_extents, fm_extent_count, fm_reserved; struct fiemap_extent fm_extents[256]; };
static struct fiemap fm;


static struct { u64 logical, physical, length; u32 flags; } ext[8192];
static u32 next;
static u64 load_extents(const char *path)
{
	u64 start = 0, total = 0; int last = 0; s64 rc;
	s64 fd = sys(SYS_openat, AT_FDCWD, (s64)path, O_RDONLY, 0);
	if (fd < 0) die("open file", fd);
	while (!last) {
		fm.fm_start = start; fm.fm_length = ~0UL - start; fm.fm_flags = FIEMAP_FLAG_SYNC;
		fm.fm_extent_count = 256; fm.fm_mapped_extents = 0;
		if ((rc = sys(SYS_ioctl, fd, FS_IOC_FIEMAP, (s64)&fm, 0)) < 0) die("FS_IOC_FIEMAP", rc);
		if (fm.fm_mapped_extents == 0) break;
		for (u32 i = 0; i < fm.fm_mapped_extents; i++) {
			struct fiemap_extent *e = &fm.fm_extents[i];
			if (next == 8192 || e->fe_logical != total || (e->fe_physical | e->fe_length) & 4095) die("extent layout", (s64)i);
			ext[next].logical = e->fe_logical; ext[next].physical = e->fe_physical; ext[next].length = e->fe_length;
			ext[next++].flags = e->fe_flags;
			total += e->fe_length; start = e->fe_logical + e->fe_length;
			if (e->fe_flags & FIEMAP_EXTENT_LAST) last = 1;
		}
	}
	sys(SYS_close, fd, 0, 0, 0);
	return total;
}

/*
 * The system calls of pinned.h on a Mac, for tests (-DPINNED_HOST): the flash is an ordinary file, and where a pinned file's pieces lie on it stands beside
 * that file in NAME.pieces, as pinfile prints it. As strict as the tablet: a file opened past the cache (O_DIRECT) takes only whole blocks at whole places,
 * and FIEMAP answers in several parts.
 */
#pragma once
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#undef O_RDONLY
#undef O_RDWR
#undef O_CREAT
#undef O_EXCL
#undef O_WRONLY
#undef AT_FDCWD
enum { O_RDONLY = 0, O_WRONLY = 1, O_RDWR = 2, O_CREAT = 0100, O_EXCL = 0200, HOST_O_DIRECT = 0200000, AT_FDCWD = -100, MAC_CREAT = 0x200, MAC_EXCL = 0x800 };
static char host_direct[1024];

static s64 host_answer(s64 rc) { return rc < 0 ? -(s64)errno : rc; }
static s64 host_fiemap(int fd, s64 arg)
{
	struct { u64 start, length; u32 flags, mapped, count, reserved; struct { u64 logical, physical, length, r[2]; u32 flags, r2[3]; } e[256]; } *m = (__typeof__(m))arg;
	char name[PATH_MAX + 8], line[256];
	if (fcntl(fd, F_GETPATH, name) < 0) return -(s64)errno;
	strcat(name, ".pieces");
	FILE *f = fopen(name, "r");
	if (!f) return -95;
	m->mapped = 0;
	while (m->mapped < 3 && m->mapped < m->count && fgets(line, sizeof(line), f)) {
		unsigned long logical, physical, length; unsigned flags;
		if (sscanf(line, "%lu %lu %lu %x", &logical, &physical, &length, &flags) != 4 || logical < m->start) continue;
		m->e[m->mapped].logical = logical; m->e[m->mapped].physical = physical; m->e[m->mapped].length = length; m->e[m->mapped].flags = flags & ~1U; m->mapped++;
	}
	if (m->mapped && !fgets(line, sizeof(line), f)) m->e[m->mapped - 1].flags |= 1;
	fclose(f);
	return 0;
}
static s64 sys(s64 n, s64 a, s64 b, s64 c, s64 d)
{
	struct stat st; s64 rc;
	switch (n) {
	case SYS_openat:
		rc = open((const char *)b, (int)(c & 3) | (c & O_CREAT ? MAC_CREAT : 0) | (c & O_EXCL ? MAC_EXCL : 0), (int)d);
		if (rc >= 0 && rc < (s64)sizeof(host_direct)) host_direct[rc] = (c & HOST_O_DIRECT) != 0;
		return host_answer(rc);
	case SYS_close: return host_answer(close((int)a));
	case SYS_read: return host_answer(read((int)a, (void *)b, (size_t)c > 70000 ? 70000 : (size_t)c));                                         /* as a pipe: in parts */
	case SYS_write: return host_answer(write((int)a, (void *)b, (size_t)c));
	case SYS_pread64: case SYS_pwrite64:
		if (host_direct[a] && ((b | c | d) & 4095)) return -22;
		return host_answer(n == SYS_pread64 ? pread((int)a, (void *)b, (size_t)c, d) : pwrite((int)a, (void *)b, (size_t)c, d));
	case SYS_fsync: return 0;
	case SYS_fallocate: return host_answer(ftruncate((int)a, d));
	case SYS_ioctl:
		if ((u64)b == FS_IOC_FIEMAP) return host_fiemap((int)a, c);
		if ((u64)b == BLKGETSIZE64) { if (fstat((int)a, &st)) return -(s64)errno; *(u64 *)c = (u64)st.st_size; return 0; }
		return (u64)b == F2FS_IOC_SET_PIN_FILE ? 0 : -25;
	case SYS_exit: fflush(NULL); _exit((int)a);
	}
	return -38;
}

/*
 * pinfile: create an F2FS pinned file and print its physical extents (Android, aarch64, no libc).
 *
 *   pinfile create  <path> <bytes>   pin an empty file, then fallocate it (blocks never move)
 *   pinfile grow    <path> <bytes>   fallocate the pinned file up to <bytes> (its existing blocks stay put)
 *   pinfile extents <path>           FIEMAP: "logical physical length" in bytes, one extent per line
 *
 * The rest reads and writes the bytes of <blockdev> under <path>'s extents, in file order (raw: past fscrypt and dm-default-key; FIEMAP physical = offset
 * in <blockdev>). <offset> counts from the start of the file; what is written must begin at a multiple of 4096 and is filled up with zeros to one.
 *   pinfile write   <path> <blockdev>                   stdin to the start of the file
 *   pinfile writeat <path> <blockdev> <offset>          stdin to <offset>
 *   pinfile read    <path> <blockdev> <bytes>           the file's first bytes to stdout
 *   pinfile readat  <path> <blockdev> <offset> <bytes>  file bytes [offset, offset+bytes) to stdout
 *   pinfile zeroat  <path> <blockdev> <offset> <bytes>  zeros over those bytes (4096-aligned)
 *
 * Build: clang --target=aarch64-linux-gnu -fuse-ld=lld -nostdlib -static -ffreestanding -fno-stack-protector -O2 pinfile.c -o pinfile
 * Test on a Mac: tools/pinned-test.sh
 */
#include "pinned.h"

static void num_to(void (*to)(const char *), u64 v)
{
	char b[24]; int i = 23;
	b[i] = 0;
	do { b[--i] = '0' + v % 10; v /= 10; } while (v);
	to(&b[i]);
}
static void num(u64 v) { num_to(out, v); }
static unsigned char buf[4 << 20];

enum what { READ, WRITE, ZERO };

/* stdin until the buffer's n bytes are full or the input ends */
static u64 fill(u64 n)
{
	u64 got = 0;
	while (got < n) {
		s64 rc = sys(SYS_read, 0, (s64)(buf + got), (s64)(n - got), 0);
		if (rc < 0) die("read stdin", rc);
		if (rc == 0) break;
		got += (u64)rc;
	}
	return got;
}

/* The file bytes [at, at + want), piece by piece. WRITE: as much of them as stdin has. */
static void range(const char *path, const char *device, enum what what, u64 at, u64 want)
{
	u64 total = load_extents(path), devsize = 0, done = 0;
	s64 rc, fd = sys(SYS_openat, AT_FDCWD, (s64)device, what == READ ? O_RDONLY : O_RDWR, 0);
	if (fd < 0) die("open blockdev", fd);
	if (at > total) die("range beyond the pinned file", (s64)at);
	if (what == WRITE) want = total - at;
	if (want > total - at) die("range beyond the pinned file", (s64)at);
	if (what != READ && at & 4095) die("writing needs a 4096-aligned offset", (s64)at);
	if (what == ZERO && want & 4095) die("zeroat needs a 4096-aligned length", (s64)want);
	if ((rc = sys(SYS_ioctl, fd, BLKGETSIZE64, (s64)&devsize, 0)) < 0) die("BLKGETSIZE64", rc);
	for (u32 i = 0; i < next; i++) if (ext[i].physical > devsize || ext[i].length > devsize - ext[i].physical) die("extent beyond blockdev", (s64)i);
	if (what == ZERO) for (u64 k = 0; k < sizeof(buf); k++) buf[k] = 0;
	for (u32 i = 0; i < next && done < want; i++) {
		if (at + done >= ext[i].logical + ext[i].length) continue;
		u64 off = at + done - ext[i].logical;
		while (off < ext[i].length && done < want) {
			u64 n = ext[i].length - off; if (n > sizeof(buf)) n = sizeof(buf); if (n > want - done) n = want - done;
			const s64 place = (s64)(ext[i].physical + off);
			if (what == READ) {
				u64 sent = 0;
				if ((rc = sys(SYS_pread64, fd, (s64)buf, (s64)n, place)) != (s64)n) die("pread", rc);
				while (sent < n) { rc = sys(SYS_write, 1, (s64)(buf + sent), (s64)(n - sent), 0); if (rc <= 0) die("write stdout", rc); sent += (u64)rc; }
			} else {
				u64 put = n;
				if (what == WRITE) {
					const u64 got = fill(n);
					put = (got + 4095) & ~4095UL;
					for (u64 k = got; k < put; k++) buf[k] = 0;
					if (got < n) { n = got; want = done + got; }            /* the input has ended */
				}
				if (put && (rc = sys(SYS_pwrite64, fd, (s64)buf, (s64)put, place)) != (s64)put) die("pwrite", rc);
			}
			off += n; done += n;
		}
	}
	if (what == WRITE && done == want && at + done == total && fill(1)) die("more input than the pinned file holds, its end is cut off", (s64)total);
	if (what != READ && (rc = sys(SYS_fsync, fd, 0, 0, 0)) < 0) die("fsync", rc);
	sys(SYS_close, fd, 0, 0, 0);
	err(what == READ ? "read " : what == WRITE ? "written " : "zeroed "); num_to(err, done); err("\n");
}

static int run(int argc, char **argv)
{
	s64 fd, rc;

	if (argc == 4 && eq(argv[1], "create")) {
		u32 pin = 1;
		fd = sys(SYS_openat, AT_FDCWD, (s64)argv[2], O_RDWR | O_CREAT | O_EXCL, 0600);
		if (fd < 0) die("open", fd);
		if ((rc = sys(SYS_ioctl, fd, F2FS_IOC_SET_PIN_FILE, (s64)&pin, 0)) < 0) die("F2FS_IOC_SET_PIN_FILE", rc);
		if ((rc = sys(SYS_fallocate, fd, 0, 0, (s64)parse(argv[3]))) < 0) die("fallocate", rc);
		if ((rc = sys(SYS_fsync, fd, 0, 0, 0)) < 0) die("fsync", rc);
		sys(SYS_close, fd, 0, 0, 0);
		out("pinned\n");
		return 0;
	}
	if (argc == 4 && eq(argv[1], "grow")) {
		fd = sys(SYS_openat, AT_FDCWD, (s64)argv[2], O_RDWR, 0);
		if (fd < 0) die("open", fd);
		if ((rc = sys(SYS_fallocate, fd, 0, 0, (s64)parse(argv[3]))) < 0) die("fallocate", rc);
		if ((rc = sys(SYS_fsync, fd, 0, 0, 0)) < 0) die("fsync", rc);
		sys(SYS_close, fd, 0, 0, 0);
		out("grown\n");
		return 0;
	}
	if (argc == 3 && eq(argv[1], "extents")) {
		const u64 total = load_extents(argv[2]);
		for (u32 i = 0; i < next; i++) {
			num(ext[i].logical); out(" "); num(ext[i].physical); out(" "); num(ext[i].length);
			out(" 0x"); { char h[9]; for (int k = 0; k < 8; k++) h[k] = "0123456789abcdef"[(ext[i].flags >> (28 - 4 * k)) & 15]; h[8] = 0; out(h); }
			out("\n");
		}
		err("total "); num_to(err, total); err("\n");
		return 0;
	}
	if (argc == 4 && eq(argv[1], "write")) { range(argv[2], argv[3], WRITE, 0, 0); return 0; }
	if (argc == 5 && eq(argv[1], "writeat")) { range(argv[2], argv[3], WRITE, parse(argv[4]), 0); return 0; }
	if (argc == 5 && eq(argv[1], "read")) { range(argv[2], argv[3], READ, 0, parse(argv[4])); return 0; }
	if (argc == 6 && eq(argv[1], "readat")) { range(argv[2], argv[3], READ, parse(argv[4]), parse(argv[5])); return 0; }
	if (argc == 6 && eq(argv[1], "zeroat")) { range(argv[2], argv[3], ZERO, parse(argv[4]), parse(argv[5])); return 0; }
	err("usage: pinfile create|grow PATH BYTES | extents PATH | write PATH BLOCKDEV | writeat PATH BLOCKDEV OFFSET | read PATH BLOCKDEV BYTES\n"
	    "       | readat|zeroat PATH BLOCKDEV OFFSET BYTES\n");
	return 2;
}

#ifdef PINNED_HOST
int main(int argc, char **argv) { return run(argc, argv); }
#else
__attribute__((naked, noreturn)) void _start(void)
{
	__asm__ volatile(
		"ldr x0, [sp]\n"
		"add x1, sp, #8\n"
		"bl entry\n");
}

__attribute__((used, noreturn)) void entry(long argc, char **argv)
{
	sys(SYS_exit, run((int)argc, argv), 0, 0, 0);
	__builtin_unreachable();
}
#endif

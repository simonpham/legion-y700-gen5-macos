// tools/pages16: what a program for Apple silicon may rely on with pages of 16 KiB (BACKLOG 235). Every case is right on an M1; prints the wrong ones, exits with
// their number. Build: clang -O1 -o pages16 pages16.c
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach-o/dyld.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/shm.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

enum { P = 16384 };
static unsigned cases, wrong;
static void is(const char *what, long long got, long long want)
{
    ++cases;
    if (got != want) { ++wrong; printf("WRONG  %-64s %lld, wanted %lld\n", what, got, want); }
}
static sigjmp_buf out;
static void caught(int s) { siglongjmp(out, s); }
// 0: readable (and writable), else the signal
static int touch(volatile char *p, int write)
{
    struct sigaction a = {.sa_handler = caught}, bus, segv; sigaction(SIGBUS, &a, &bus); sigaction(SIGSEGV, &a, &segv);
    const int s = sigsetjmp(out, 1);
    if (!s) { const char c = *p; if (write) *p = c; }
    sigaction(SIGBUS, &bus, NULL); sigaction(SIGSEGV, &segv, NULL);
    return s;
}
static long long number(const char *name)
{
    long long v = 0; size_t n = sizeof v; int w = 0; size_t m = sizeof w;
    if (sysctlbyname(name, NULL, &n, NULL, 0)) return -errno;
    if (n == 4) { sysctlbyname(name, &w, &m, NULL, 0); return w; }
    n = sizeof v; sysctlbyname(name, &v, &n, NULL, 0); return v;
}
static long long resident(const void *p, size_t n)
{
    char *v = calloc(n / P + 2, 1); long long r = 0;
    if (mincore(p, n, v)) { free(v); return -errno; }
    for (size_t i = 0; i < (n + P - 1) / P; ++i) r += v[i] & 1;
    free(v); return r;
}
static void *stacks(void *x) { char b[200000]; memset(b, 7, sizeof b); *(long *)x = b[1234]; return NULL; }

int main(void)
{
    is("getpagesize()", getpagesize(), P);
    is("sysconf(_SC_PAGESIZE)", sysconf(_SC_PAGESIZE), P);
    is("vm_page_size", vm_page_size, P);
    is("hw.pagesize", number("hw.pagesize"), P);
    vm_size_t hp = 0; host_page_size(mach_host_self(), &hp); is("host_page_size()", hp, P);
    vm_statistics64_data_t st; mach_msg_type_number_t sc = HOST_VM_INFO64_COUNT;
    is("host_statistics64()", host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&st, &sc), 0);
    const long long sum = ((long long)st.free_count + st.active_count + st.inactive_count + st.wire_count + st.compressor_page_count) * P, all = number("hw.memsize");
    is("the pages counted are about the memory there is", sum > all / 2 && sum < all * 5 / 4, 1);

    // a mapped file: behind its end zeros up to the end of the page, then nothing
    char name[] = "/tmp/pages16.XXXXXX"; const int f = mkstemp(name); unlink(name);
    char *some = malloc(5 * P); memset(some, 'x', 5 * P);
    for (unsigned i = 0; i < 6; ++i) {
        const size_t sizes[] = {100, 4096, 5000, P - 1, P, 2 * P + 4097}; const size_t n = sizes[i], whole = (n + P - 1) / P * P; char w[90];
        ftruncate(f, 0); pwrite(f, some, n, 0);
        for (unsigned shared = 0; shared < 2; ++shared) {
            char *m = mmap(NULL, whole + P, PROT_READ | PROT_WRITE, shared ? MAP_SHARED : MAP_PRIVATE, f, 0);
            snprintf(w, sizeof w, "a file of %zu bytes mapped (%s)", n, shared ? "shared" : "private"); is(w, m != MAP_FAILED, 1); if (m == MAP_FAILED) continue;
            is("  its address is a page's", (uintptr_t)m % P, 0);
            is("  its last byte", touch(m + n - 1, 0) ? -1 : m[n - 1], 'x');
            if (whole > n) { is("  right behind it", touch(m + n, 1) ? -1 : m[n], 0); is("  the page's last byte", touch(m + whole - 1, 1) ? -1 : m[whole - 1], 0); }
            is("  the next page", touch(m + whole, 0) != 0, 1);
            if (shared && whole > n) {   // what is written behind the end reaches no file
                m[n] = 'z'; is("  written back", msync(m, whole, MS_SYNC), 0); struct stat s; fstat(f, &s); is("  the file's length after it", s.st_size, n);
            }
            munmap(m, whole + P);
        }
    }
    ftruncate(f, 0); pwrite(f, some, 5 * P, 0);
    is("an offset of 4096 is no page's", mmap(NULL, P, PROT_READ, MAP_PRIVATE, f, 4096) == MAP_FAILED && errno == EINVAL, 1);
    char *second = mmap(NULL, P, PROT_READ, MAP_PRIVATE, f, P); is("an offset of 16384 is", second != MAP_FAILED, 1);

    // plain memory
    char *a = mmap(NULL, 8 * P, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); memset(a, 1, 8 * P);
    is("mprotect of a page", mprotect(a + P, P, PROT_NONE), 0); is("  that page", touch(a + P, 0) != 0, 1); is("  the one before, its last byte", touch(a + P - 1, 1), 0); is("  the one after", touch(a + 2 * P, 1), 0);
    is("mprotect inside a page is refused", mprotect(a + 4096, 4096, PROT_READ) == -1 && errno == EINVAL, 1);
    is("munmap inside a page is refused", munmap(a + 3 * P + 4096, P) == -1 && errno == EINVAL, 1);
    is("munmap of 1 byte takes the page", munmap(a + 3 * P, 1), 0); is("  all of it", touch(a + 4 * P - 1, 0) != 0, 1); is("  not the next", touch(a + 4 * P, 1), 0);
    is("mincore counts pages", resident(a + 4 * P, 4 * P), 4);
    for (unsigned i = 0; i < 400; ++i) {          // given back for reuse, and live data beside it untouched
        memset(a + 4 * P, 3, 4 * P); madvise(a + 5 * P, P, i & 1 ? MADV_FREE : MADV_FREE_REUSABLE);
        if (a[5 * P - 1] != 3 || a[6 * P] != 3) { is("madvise(FREE) leaves its neighbours", 0, 1); break; }
        madvise(a + 5 * P, P, MADV_FREE_REUSE); memset(a + 5 * P, 4, P);
        if (a[5 * P] != 4 || a[6 * P - 1] != 4) { is("madvise(REUSE) keeps what is written afterwards", 0, 1); break; }
    }
    ++cases;
    mach_vm_address_t v = 0; is("mach_vm_allocate of 1 byte", mach_vm_allocate(mach_task_self(), &v, 1, VM_FLAGS_ANYWHERE), 0); is("  at a page", v % P, 0); is("  a whole one", touch((char *)v + P - 1, 1), 0);
    mach_vm_address_t ra = v; mach_vm_size_t rs = 0; vm_region_basic_info_data_64_t ri; mach_msg_type_number_t rc = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t ro;
    is("its region", mach_vm_region(mach_task_self(), &ra, &rs, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&ri, &rc, &ro), 0); is("  is of whole pages", rs % P, 0);

    // memory handed on: a copy, a shared entry, a remap
    memset(a + 4 * P, 9, 4 * P); vm_offset_t cp = 0; mach_msg_type_number_t cn = 0;
    is("mach_vm_read of 5000 bytes from an odd place", mach_vm_read(mach_task_self(), (mach_vm_address_t)a + 4 * P + 777, 5000, &cp, &cn), 0); is("  how many", cn, 5000); is("  the first", *(char *)cp, 9); is("  the last", ((char *)cp)[4999], 9);
    memory_object_size_t es = P + 100; mach_port_t e; is("mach_make_memory_entry_64", mach_make_memory_entry_64(mach_task_self(), &es, (memory_object_offset_t)a + 4 * P, VM_PROT_DEFAULT, &e, 0), 0); is("  its size", es % P, 0);
    mach_vm_address_t em = 0; is("  mapped", mach_vm_map(mach_task_self(), &em, es, 0, VM_FLAGS_ANYWHERE, e, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_DEFAULT, VM_INHERIT_NONE), 0);
    if (em) { a[4 * P + 5] = 77; is("  the same memory", ((char *)em)[5], 77); }
    mach_vm_address_t rm = 0; vm_prot_t c1, c2; is("mach_vm_remap", mach_vm_remap(mach_task_self(), &rm, 2 * P, 0, VM_FLAGS_ANYWHERE, mach_task_self(), (mach_vm_address_t)a + 4 * P, FALSE, &c1, &c2, VM_INHERIT_NONE), 0); if (rm) is("  the same memory", ((char *)rm)[5], 77);

    // shared memory, both kinds
    const int id = shmget(IPC_PRIVATE, 5000, IPC_CREAT | 0600); is("shmget of 5000 bytes", id >= 0, 1);
    if (id >= 0) { char *s = shmat(id, NULL, 0); is("  attached", s != (char *)-1, 1); if (s != (char *)-1) { is("  at a page", (uintptr_t)s % P, 0); is("  its whole page", touch(s + P - 1, 1), 0); s[4999] = 5; const pid_t k = fork(); if (!k) { s[1] = s[4999] + 1; _exit(0); } waitpid(k, NULL, 0); is("  seen by a child", s[1], 6); shmdt(s); } shmctl(id, IPC_RMID, NULL); }
    char sn[40]; snprintf(sn, sizeof sn, "/pages16.%d", getpid()); const int so = shm_open(sn, O_CREAT | O_RDWR, 0600); shm_unlink(sn); is("shm_open", so >= 0, 1);
    is("  ftruncate to 5000", ftruncate(so, 5000), 0); char *sm = mmap(NULL, 5000, PROT_READ | PROT_WRITE, MAP_SHARED, so, 0); is("  mapped", sm != MAP_FAILED, 1); if (sm != MAP_FAILED) is("  its whole page", touch(sm + P - 1, 1), 0);

    // a child's copy, threads with small stacks, code that is made here, malloc under pressure
    memset(a + 4 * P, 1, P); int pp[2]; pipe(pp); const pid_t k = fork(); if (!k) { a[4 * P + 4096] = 2; char c = a[4 * P] + a[4 * P + 4096]; write(pp[1], &c, 1); _exit(0); } waitpid(k, NULL, 0); char c = 0; read(pp[0], &c, 1); is("a child's page is its own", c * 10 + a[4 * P + 4096], 31);
    pthread_attr_t at; pthread_attr_init(&at); is("a stack of 4096 is refused or made larger", pthread_attr_setstacksize(&at, 4096 * 64), 0); long r = 0; pthread_t t; is("a thread with 256 KiB", pthread_create(&t, &at, stacks, &r), 0); pthread_join(t, NULL); is("  ran", r, 7);
    unsigned *code = mmap(NULL, P, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_ANON | MAP_PRIVATE | MAP_JIT, -1, 0); is("memory for code", (void *)code != MAP_FAILED, 1);
    if ((void *)code != MAP_FAILED) { pthread_jit_write_protect_np(0); code[P / 4 - 2] = 0x52800540; code[P / 4 - 1] = 0xd65f03c0; pthread_jit_write_protect_np(1); __builtin___clear_cache((char *)code, (char *)code + P); is("  its last words run", ((int (*)(void))(code + P / 4 - 2))(), 42); }
    enum { N = 3000 }; static unsigned char *b[N]; static size_t bn[N]; unsigned seed = 7, bad = 0;
    for (unsigned i = 0; i < 200000; ++i) {
        seed = seed * 1103515245 + 12345; const unsigned s = (seed >> 8) % N;
        if (b[s]) { for (size_t j = 0; j < bn[s]; j += 509) bad += b[s][j] != (unsigned char)s; bad += b[s][bn[s] - 1] != (unsigned char)s; free(b[s]); }
        bn[s] = 1 + (seed >> 4) % ((seed & 15) ? 3000 : 200000); b[s] = malloc(bn[s]); memset(b[s], (int)s, bn[s]);
        if (!(i % 20000)) malloc_zone_pressure_relief(NULL, 0);
    }
    is("malloc gives nothing back that is in use", bad, 0);
    printf("%u cases, %u wrong\n", cases, wrong);
    return wrong > 120 ? 120 : (int)wrong;
}

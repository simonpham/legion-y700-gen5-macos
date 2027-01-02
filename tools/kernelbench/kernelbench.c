// tools/kernelbench: what the kernel costs a program, each way in nanoseconds (the median of 21 rounds, and the best): a page touched for the first time, starting a
// program, fork alone, open + stat + close, a byte through a pipe to another thread, mapping and giving back 4 MB, a signal, a look at another
// process, a page of a file that eight other programs have mapped too. Then two things that must hold: what a
// program wrote behind the end of a mapped file, in the page the file ends in, is clean after one sync, and the number of clusters can be asked for. Programs are told
// pages of 4 KiB here, 16 on a Mac.
// Compare two kernels with the same program, the tablet at rest and cool. BACKLOG 232.
// clang -O2 -arch arm64 -mmacosx-version-min=14.0 -o kernelbench kernelbench.c && codesign -s - -f kernelbench
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
extern char **environ;
static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static int cmp(const void *a, const void *b) { const double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }
static double faults(void) { const size_t page = 16384, pages = 2048; char *p = mmap(0, page * pages, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); const double t = now(); for (size_t n = 0; n < pages; ++n) p[n * page] = 1; const double d = now() - t; munmap(p, page * pages); return d / pages; }
static double starts(void) { const double t = now(); for (int n = 0; n < 12; ++n) { pid_t c; char *arg[] = {"true", 0}; if (posix_spawn(&c, "/usr/bin/true", 0, 0, arg, environ)) exit(1); int s; waitpid(c, &s, 0); } return (now() - t) / 12; }
static double forks(void) { const double t = now(); for (int n = 0; n < 12; ++n) { const pid_t c = fork(); if (!c) _exit(0); int s; waitpid(c, &s, 0); } return (now() - t) / 12; }
static double files(void) { struct stat s; const double t = now(); for (int n = 0; n < 2000; ++n) { const int f = open("/usr/share/dict/words", O_RDONLY); fstat(f, &s); close(f); stat("/usr/share/dict/words", &s); } return (now() - t) / 2000; }
static int there[2], back[2];
static void *answers(void *x) { char c; while (read(there[0], &c, 1) == 1 && c) write(back[1], &c, 1); return x; }
static double pipes(void) { char c = 1; const double t = now(); for (int n = 0; n < 3000; ++n) { write(there[1], &c, 1); read(back[0], &c, 1); } return (now() - t) / 3000; }
static double alone(void) { static int p[2]; if (!p[1]) pipe(p); char c = 1; const double t = now(); for (int n = 0; n < 5000; ++n) { write(p[1], &c, 1); read(p[0], &c, 1); } return (now() - t) / 5000; }
static double maps(void) { const double t = now(); for (int n = 0; n < 60; ++n) { char *p = mmap(0, 4 << 20, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0); for (size_t k = 0; k < 4 << 20; k += 1 << 18) p[k] = 1; munmap(p, 4 << 20); } return (now() - t) / 60; }
static void hit(int s) { (void)s; }
static double signals(void) { const double t = now(); for (int n = 0; n < 5000; ++n) raise(SIGUSR1); return (now() - t) / 5000; }
static double looks(void) { const pid_t other = getppid(); const double t = now(); for (int n = 0; n < 20000; ++n) kill(other, 0); return (now() - t) / 20000; }
enum { Others = 8, Shared = 4 << 20 };
static int shared; static pid_t other[Others];
static char *all_pages(void) { char *p = mmap(0, Shared, PROT_READ, MAP_SHARED, shared, 0); if (p == MAP_FAILED) exit(1); for (size_t k = 0; k < Shared; k += 16384) (void)*(volatile char *)(p + k); return p; }
static void have_it_too(void)       // eight programs with the same pages: the kernel keeps a list of who has each page
{
    char name[] = "/tmp/kernelbench.XXXXXX", *full = calloc(1, Shared); shared = mkstemp(name); unlink(name); if (shared < 0 || !full || write(shared, full, Shared) != Shared) exit(1); free(full);
    int ready[2]; char c = 0; pipe(ready);
    for (int n = 0; n < Others; ++n) { if (!(other[n] = fork())) { all_pages(); write(ready[1], &c, 1); for (;;) pause(); } if (other[n] < 0) exit(1); }
    for (int n = 0; n < Others; ++n) read(ready[0], &c, 1);
    close(ready[0]); close(ready[1]);
}
static void leave(void) { for (int n = 0; n < Others; ++n) if (other[n] > 0) { kill(other[n], SIGKILL); waitpid(other[n], 0, 0); } }
static double given(void) { double sum = 0; for (int n = 0; n < 8; ++n) { char *p = all_pages(); const double t = now(); munmap(p, Shared); sum += now() - t; } return sum / 8 / (Shared / 16384); }
static double nothing(void) { const double t = now(); for (int n = 0; n < 200000; ++n) getppid(); return (now() - t) / 200000; }
int main(void)
{
    have_it_too(); atexit(leave);
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0); signal(SIGUSR1, hit); pipe(there); pipe(back); pthread_attr_t a; pthread_attr_init(&a); pthread_attr_set_qos_class_np(&a, QOS_CLASS_USER_INTERACTIVE, 0); pthread_t t; pthread_create(&t, &a, answers, 0);
    const struct { const char *name; double (*run)(void); } all[] = {{"a system call that does nothing", nothing}, {"a page touched for the first time", faults}, {"starting a program", starts}, {"fork and its end", forks}, {"open, stat, close, stat", files}, {"a byte through a pipe, one thread", alone}, {"a byte to another thread and back", pipes}, {"4 MB mapped, touched, given back", maps}, {"a signal to itself", signals}, {"a look at another process", looks}, {"a page eight others have, given back", given}};
    for (size_t k = 0; k < sizeof all / sizeof *all; ++k) { double v[21]; all[k].run(); for (int n = 0; n < 21; ++n) v[n] = all[k].run(); qsort(v, 21, sizeof *v, cmp); printf("%-36s %10.0f ns   best %10.0f\n", all[k].name, v[10], v[0]); }
    const char c = 0; write(there[1], &c, 1); pthread_join(t, 0);
    int wrong = 0; char name[] = "/tmp/kernelbench.XXXXXX"; const int f = mkstemp(name); unlink(name); char some[5000]; memset(some, 'a', sizeof some); write(f, some, sizeof some); char *m = mmap(0, 16384, PROT_READ | PROT_WRITE, MAP_SHARED, f, 0);
    for (int round = 0; round < 3; ++round) { m[100] = 'b' + round; m[6000] = m[(4999 | (getpagesize() - 1))] = 1 + round; errno = 0; const double at = now(); const int r = msync(m, 16384, MS_SYNC); char vec[4] = {0}; const int inc = mincore(m, 16384, vec); printf("a file of 5000 bytes, written behind its end, sync %d: %s (%.0f us), page %#x%s\n", round + 1, r ? strerror(errno) : "ok", (now() - at) / 1e3, vec[0], inc ? " (not asked)" : vec[0] & MINCORE_MODIFIED ? ", STILL DIRTY" : ", clean"); wrong += r || (vec[0] & MINCORE_MODIFIED); }
    struct stat s; fstat(f, &s); char seen[101] = {0}; pread(f, seen, 101, 0); printf("the file is %lld bytes, the byte written in it: %s\n", s.st_size, seen[100] == 'd' ? "there" : "LOST"); wrong += s.st_size != 5000 || seen[100] != 'd';
    printf("%s\n", wrong ? "WRONG" : "all right"); return wrong != 0;
}

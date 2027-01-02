// bgwork [THREADS] [SECONDS] [ROUNDS]: background work of a fixed kind, as Spotlight's index or a backup makes it, in turns with debug.baldur_cpu_background 0 and 1. Says how much got done, what the
// tablet took meanwhile, and what the work cost for each piece. Only on battery: with the charger on, debug.baldur_draw is not the tablet's own.
// A second program in front (FRONT) asks for 2 ms of work every 16 ms, as an animation does, and says how late it was: that must not get worse.
// Build: cc -O2 -o bgwork bgwork.c
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

static atomic_int stop;
static atomic_ullong done;
static double now(void) { struct timespec t; clock_gettime(CLOCK_UPTIME_RAW, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static unsigned long long piece(unsigned long long x)                // a mix of sums, jumps and memory that stays in the cache
{
    static _Thread_local unsigned table[4096];
    for (int i = 0; i < 20000; ++i) { x = x * 6364136223846793005ull + 1442695040888963407ull; table[x >> 52] += (unsigned)x; if (table[x >> 40 & 4095] & 1) x ^= x >> 17; }
    return x;
}
static void *behind(void *at)
{
    setpriority(PRIO_DARWIN_THREAD, 0, PRIO_DARWIN_BG);
    unsigned long long x = (unsigned long long)at + 1;
    while (!atomic_load_explicit(&stop, memory_order_relaxed)) x = piece(x), atomic_fetch_add_explicit(&done, 1, memory_order_relaxed);
    return (void *)(x & 1);
}
static double worst, late; static int frames;
static void *front(void *unused)
{
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    unsigned long long x = 3;
    while (!atomic_load(&stop)) {
        const double from = now();
        for (int i = 0; i < 40; ++i) x = piece(x);
        const double took = now() - from;
        late += took; if (took > worst) worst = took; ++frames;
        if (took < 0.016) usleep((useconds_t)((0.016 - took) * 1e6));
    }
    return (void *)(x & 1);
}
static int number(const char *name) { int v = -1; size_t n = sizeof v; return sysctlbyname(name, &v, &n, NULL, 0) ? -1 : v; }

int main(int argc, char **argv)
{
    const int threads = argc > 1 ? atoi(argv[1]) : 2, seconds = argc > 2 ? atoi(argv[2]) : 20, rounds = argc > 3 ? atoi(argv[3]) : 2;
    const int before = number("debug.baldur_cpu_background");
    if (before < 0) return puts("this kernel has no debug.baldur_cpu_background"), 2;
    for (int r = 0; r < 2 * rounds; ++r) {
        int mode = r & 1;
        if (sysctlbyname("debug.baldur_cpu_background", NULL, NULL, &mode, sizeof mode)) return perror("debug.baldur_cpu_background"), 2;
        atomic_store(&stop, 0); atomic_store(&done, 0); worst = late = 0; frames = 0;
        pthread_t t[17];
        for (int i = 0; i < threads && i < 16; ++i) pthread_create(&t[i], NULL, behind, (void *)(long)i);
        pthread_create(&t[16], NULL, front, NULL);
        sleep(3);                                                   // the battery's number follows after a while
        const double from = now(); const unsigned long long had = atomic_load(&done);
        double draw = 0; int looks = 0;
        for (int s = 3; s < seconds; ++s) { sleep(1); const int mw = number("debug.baldur_draw"); if (mw > 0) draw += mw, ++looks; }
        const double took = now() - from; const double pieces = (double)(atomic_load(&done) - had) / took;
        atomic_store(&stop, 1);
        for (int i = 0; i < threads && i < 16; ++i) pthread_join(t[i], NULL);
        pthread_join(t[16], NULL);
        const double mw = looks ? draw / looks : 0;
        printf("background %s: %7.0f pieces a second, %5.0f mW, %.3f mJ a piece; in front %.2f ms on average, %.2f at worst, %d times\n", mode ? "slow" : "as ever", pieces, mw, pieces ? mw / pieces : 0,
               frames ? late / frames * 1e3 : 0, worst * 1e3, frames);
        fflush(stdout);
        sleep(2);
    }
    int back = before;
    sysctlbyname("debug.baldur_cpu_background", NULL, NULL, &back, sizeof back);
    return 0;
}

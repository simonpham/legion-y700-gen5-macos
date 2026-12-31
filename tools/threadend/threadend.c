// threadend [AT_ONCE [EACH [STACK_MB [QOS]]]]: starts EACH threads one after another from each of AT_ONCE threads and waits for the end of each (pthread_join).
// Says how many threads the kernel still counts for this program while that goes on, and how long the finished ones take to go away. LLVM works like that: one
// thread with a large stack for each module it compiles. LOOK=1: what the threads are doing whenever their number has doubled. SERIES=1: milliseconds:threads now/threads done, twice
// in a millisecond. QOS: ui, in (user-initiated), ut, bg; the starting threads run at it.
#include <mach/mach.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static int at_once = 8, each = 500, stack = 8; static qos_class_t qos = QOS_CLASS_USER_INITIATED; static atomic_int done, failed;
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
// what the threads do at a moment with many of them: running or ready, waiting, stopped; and how many are in the call that ends a thread or wakes the one that waits for it
static void look(void) { thread_act_array_t l; mach_msg_type_number_t n = 0; if (task_threads(mach_task_self(), &l, &n)) return; int st[8] = {0}, idle = 0, bad = 0, pri[128] = {0}; long cpu = 0;
    for (unsigned i = 0; i < n; i++) { thread_extended_info_data_t e; mach_msg_type_number_t k = THREAD_EXTENDED_INFO_COUNT;
        if (thread_info(l[i], THREAD_EXTENDED_INFO, (thread_info_t)&e, &k)) bad++; else { st[e.pth_run_state & 7]++; idle += !!(e.pth_flags & TH_FLAGS_IDLE); pri[e.pth_curpri & 127]++; cpu += e.pth_user_time + e.pth_system_time; }
        mach_port_deallocate(mach_task_self(), l[i]); }
    printf("  %u threads: %d running or ready, %d stopped, %d waiting, %d waiting and not to be interrupted, %d halted, %d without an answer; priorities", n, st[TH_STATE_RUNNING], st[TH_STATE_STOPPED],
           st[TH_STATE_WAITING], st[TH_STATE_UNINTERRUPTIBLE], st[TH_STATE_HALTED], bad); for (int i = 0; i < 128; i++) if (pri[i]) printf(" %d:%d", i, pri[i]); printf("\n");
    vm_deallocate(mach_task_self(), (vm_address_t)l, n * sizeof *l); }
static int count(void) { thread_act_array_t l; mach_msg_type_number_t n = 0; if (task_threads(mach_task_self(), &l, &n)) return -1;
    for (unsigned i = 0; i < n; i++) mach_port_deallocate(mach_task_self(), l[i]); vm_deallocate(mach_task_self(), (vm_address_t)l, n * sizeof *l); return (int)n; }
static void *work(void *p) { volatile char b[65536]; for (unsigned i = 0; i < sizeof b; i += 4096) b[i] = 1; volatile double x = 1; for (int i = 0; i < 100000; i++) x = x * 1.0000001; return p; }
static void *starter(void *p) {
    pthread_set_qos_class_self_np(qos, 0); pthread_attr_t a; pthread_attr_init(&a); pthread_attr_setstacksize(&a, (size_t)stack << 20);
    for (int i = 0; i < each; i++) { pthread_t t; if (pthread_create(&t, &a, work, 0)) { atomic_fetch_add(&failed, 1); usleep(1000); continue; } pthread_join(t, 0); atomic_fetch_add(&done, 1); }
    return p; }
int main(int c, char **v) {
    if (c > 1) at_once = atoi(v[1]); if (c > 2) each = atoi(v[2]); if (c > 3) stack = atoi(v[3]);
    if (c > 4) qos = !strcmp(v[4], "ui") ? QOS_CLASS_USER_INTERACTIVE : !strcmp(v[4], "ut") ? QOS_CLASS_UTILITY : !strcmp(v[4], "bg") ? QOS_CLASS_BACKGROUND : QOS_CLASS_USER_INITIATED;
    const int before = count(); pthread_t s[at_once]; const double t0 = now(); int most = 0, shown = 40;
    for (int i = 0; i < at_once; i++) pthread_create(&s[i], 0, starter, 0);
    if (getenv("SERIES")) { pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0); static struct { double t; int done, n; } r[20000]; int k = 0;
        while (k < 20000 && atomic_load(&done) + atomic_load(&failed) < at_once * each) { r[k].t = now() - t0; r[k].done = atomic_load(&done); r[k++].n = count(); usleep(500); }
        for (int i = 0; i < k; i++) if (r[i].n > most) most = r[i].n;
        for (int i = 0; i < k; i++) printf("%.1f:%d/%d ", r[i].t * 1000, r[i].n - before, r[i].done); printf("\n"); }
    while (atomic_load(&done) + atomic_load(&failed) < at_once * each) { const int n = count(); if (n > most) most = n; if (n > shown * 2 && getenv("LOOK")) { look(); shown = n; } usleep(2000); }
    for (int i = 0; i < at_once; i++) pthread_join(s[i], 0);
    const double t1 = now(); const int left = count(); while (count() > before && now() - t1 < 10) usleep(500);
    printf("%d threads from %d starters in %.2f s: at most %d at the same time, %d left over at the end, gone after %.0f ms; %d could not start\n",
           atomic_load(&done), at_once, t1 - t0, most - before, left - before, (now() - t1) * 1000, atomic_load(&failed));
    return most - before > at_once * 6; }

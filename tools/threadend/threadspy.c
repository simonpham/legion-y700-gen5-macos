// threadspy.dylib (DYLD_INSERT_LIBRARIES): watches its program from inside. As soon as it has more than 100 threads, and at every further 100, it writes to the file
// THREADSPY names: how many are ready, waiting or already gone, their priorities, how busy each core was since the last look, and which threads used it.
#include <mach/mach.h>
#include <mach/processor_info.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static unsigned last[16][CPU_STATE_MAX]; static struct { uint64_t id, ns; } was[4096], is[4096]; static int nwas;
static void cores(FILE *f) { natural_t n; processor_info_array_t i; mach_msg_type_number_t k; if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &n, &i, &k)) return;
    fprintf(f, "  cores busy:"); for (natural_t c = 0; c < n && c < 16; c++) { unsigned *t = (unsigned *)i + c * CPU_STATE_MAX, d[CPU_STATE_MAX], all = 0;
        for (int s = 0; s < CPU_STATE_MAX; s++) { d[s] = t[s] - last[c][s]; last[c][s] = t[s]; all += d[s]; } fprintf(f, " %u%%", all ? 100 - 100 * d[CPU_STATE_IDLE] / all : 0); }
    fprintf(f, "\n"); vm_deallocate(mach_task_self(), (vm_address_t)i, k * sizeof(int)); }
static void look(FILE *f, double t, int full) { thread_act_array_t l; mach_msg_type_number_t n = 0; if (task_threads(mach_task_self(), &l, &n)) return; int st[8] = {0}, bad = 0, pri[2][128] = {{0}}, nis = 0;
    for (unsigned i = 0; i < n; i++) { thread_extended_info_data_t e; mach_msg_type_number_t k = THREAD_EXTENDED_INFO_COUNT; thread_identifier_info_data_t id = {0}; mach_msg_type_number_t m = THREAD_IDENTIFIER_INFO_COUNT;
        if (thread_info(l[i], THREAD_EXTENDED_INFO, (thread_info_t)&e, &k)) bad++; else { st[e.pth_run_state & 7]++; pri[e.pth_run_state == TH_STATE_RUNNING][e.pth_curpri & 127]++;
            thread_info(l[i], THREAD_IDENTIFIER_INFO, (thread_info_t)&id, &m); uint64_t ns = e.pth_user_time + e.pth_system_time, before = 0; for (int j = 0; j < nwas; j++) if (was[j].id == id.thread_id) { before = was[j].ns; break; }
            if (nis < 4096) { is[nis].id = id.thread_id; is[nis++].ns = ns; }
            if (full && nwas && ns - before > 2000000) fprintf(f, "  thread %llu '%s' pri %d state %d used %.1f ms\n", id.thread_id, e.pth_name, e.pth_curpri, e.pth_run_state, (ns - before) / 1e6); }
        mach_port_deallocate(mach_task_self(), l[i]); }
    memcpy(was, is, sizeof was); nwas = nis;
    if (full) { fprintf(f, "%.3f s: %u threads, %d ready, %d waiting, %d not to be interrupted, %d gone; ready by priority", t, n, st[TH_STATE_RUNNING], st[TH_STATE_WAITING], st[TH_STATE_UNINTERRUPTIBLE], bad);
        for (int i = 0; i < 128; i++) if (pri[1][i]) fprintf(f, " %d:%d", i, pri[1][i]); fprintf(f, "; waiting"); for (int i = 0; i < 128; i++) if (pri[0][i]) fprintf(f, " %d:%d", i, pri[0][i]); fprintf(f, "\n"); cores(f); fflush(f); }
    vm_deallocate(mach_task_self(), (vm_address_t)l, n * sizeof *l); }
static void *watch(void *path) { pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0); FILE *f = fopen(path, "w"); if (!f) return 0; const double t0 = now(); unsigned shown = 0; cores(f);
    for (;;) { usleep(10000); thread_act_array_t l; mach_msg_type_number_t n = 0; if (task_threads(mach_task_self(), &l, &n)) continue; for (unsigned i = 0; i < n; i++) mach_port_deallocate(mach_task_self(), l[i]);
        vm_deallocate(mach_task_self(), (vm_address_t)l, n * sizeof *l); const unsigned step = n / 100; if (step > shown) look(f, now() - t0, 1); shown = step; } }
__attribute__((constructor)) static void start(void) { char *p = getenv("THREADSPY"); if (!p || !*p) return; pthread_t t; pthread_create(&t, 0, watch, strdup(p)); pthread_detach(t); }

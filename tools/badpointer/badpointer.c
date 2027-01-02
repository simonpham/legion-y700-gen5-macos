// tools/badpointer: hands the kernel program counters whose signature is wrong, for another thread and back from a signal. macOS must end the program or refuse; a
// kernel that checks them with an instruction that traps (FEAT_FPAC) stops the whole tablet instead. DON'T run it on an image older than kernel patch 0150.
// clang -O1 -arch arm64e -mmacosx-version-min=14.0 -o badpointer badpointer.c && codesign -s - -f badpointer
#include <mach/mach.h>
#include <pthread.h>
#include <ptrauth.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <sys/ucontext.h>
#include <unistd.h>
static void *waits(void *x) { for (;;) usleep(1000); return x; }
static void *pointer(const void *p, int bit) { return (void *)((uintptr_t)p ^ 1ull << bit); }
static int other(int bit)
{
    pthread_t t; pthread_create(&t, 0, waits, 0); thread_act_t port = pthread_mach_thread_np(t); arm_thread_state64_t s; mach_msg_type_number_t n = ARM_THREAD_STATE64_COUNT; thread_suspend(port);
    if (thread_get_state(port, ARM_THREAD_STATE64, (thread_state_t)&s, &n)) return 90; s.__opaque_pc = pointer(s.__opaque_pc, bit); const kern_return_t r = thread_set_state(port, ARM_THREAD_STATE64, (thread_state_t)&s, n); if (r) return 10 + (r & 31); thread_resume(port); usleep(50000); return 1;
}
static int gBit;
static void hit(int s, siginfo_t *i, void *c) { (void)s, (void)i; ucontext_t *u = c; u->uc_mcontext->__ss.__opaque_pc = pointer(u->uc_mcontext->__ss.__opaque_pc, gBit); }
static int back(int bit) { struct sigaction a = {.sa_sigaction = hit, .sa_flags = SA_SIGINFO}; sigaction(SIGUSR1, &a, 0); gBit = bit; raise(SIGUSR1); return 1; }
int main(void)
{
    int fpac = -1; size_t n = sizeof fpac; sysctlbyname("hw.optional.arm.FEAT_FPAC", &fpac, &n, 0, 0); printf("this CPU traps on a wrong signature (FEAT_FPAC): %d\n", fpac); fflush(stdout);
    const int bits[] = {48, 50, 53, 54, 56, 60, 63}; int went = 0;
    for (int way = 0; way < 2; ++way) for (unsigned k = 0; k < sizeof bits / sizeof *bits; ++k) {
        const pid_t c = fork(); if (!c) _exit(way ? back(bits[k]) : other(bits[k])); int s; waitpid(c, &s, 0);
        printf("%s, bit %d turned: %s %d\n", way ? "back from a signal" : "another thread's place", bits[k], WIFSIGNALED(s) ? "the program was ended by signal" : WEXITSTATUS(s) >= 10 ? "refused, error" : "NOTHING HAPPENED", WIFSIGNALED(s) ? WTERMSIG(s) : WEXITSTATUS(s) - 10); went += !WIFSIGNALED(s) && WEXITSTATUS(s) < 10; fflush(stdout);
    }
    printf("%s, and the system is still here\n", went ? "SOME WENT THROUGH" : "all caught"); return went != 0;
}

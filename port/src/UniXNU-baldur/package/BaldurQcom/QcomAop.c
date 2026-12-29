/* SPDX-License-Identifier: BSD-2-Clause-Patent */
#include "QcomAop.h"

#define TURN_MS 5000u       /* longer than the longest handshake and one line after it */
#define OPEN_MS 3000u
#define TAKE_MS 1000u

static uint32_t turn;

/* Client 0 of the doorbells is the AOP, signal 0 its mailbox. */
static void ring(void *bell)
{
#if defined(__aarch64__) && defined(KERNEL)
    __asm__ volatile("dsb sy" ::: "memory");
#endif
    ((volatile uint32_t *)bell)[0x0c / 4] = 0;
#if defined(__aarch64__) && defined(KERNEL)
    __asm__ volatile("dsb sy" ::: "memory");
#endif
}

static int take(const QcomAopWay *way)
{
    for (unsigned ms = 0;; ++ms) {
        uint32_t nobody = 0;
        if (__atomic_compare_exchange_n(&turn, &nobody, 1u, 0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) return 1;
        if (ms == TURN_MS) return 0;
        way->pause();
    }
}
static void give(void) {__atomic_store_n(&turn, 0u, __ATOMIC_RELEASE);}

static int wait_open(QcomQmp *q, const QcomAopWay *way, unsigned ms)
{
    int state = qcom_qmp_step(q);
    for (; state != QcomQmpOpen && state >= 0 && ms; --ms) {
        way->pause();
        state = qcom_qmp_step(q);
    }
    return state == QcomQmpOpen;
}

/* With the turn. How far the handshake is stands in the shared memory itself, so nothing is remembered here that a sleep of the AOP could make untrue: a
 * channel that is open is used as it is. */
static int opened(QcomQmp *q, const QcomAopWay *way)
{
    qcom_qmp_init(q, way->ram, QCOM_AOP_RAM_BYTES, ring, (void *)way->bell);
    return wait_open(q, way, OPEN_MS);
}

int qcom_aop_open(const QcomAopWay *way)
{
    QcomQmp q;
    if (!take(way)) return QcomAopNoTurn;
    const int ok = opened(&q, way);
    give();
    return ok ? QcomAopTaken : QcomAopNotOpen;
}

int qcom_aop_tell(const QcomAopWay *way, const char *text)
{
    QcomQmp q;
    if (!take(way)) return QcomAopNoTurn;
    int rc = opened(&q, way) ? QcomAopTaken : QcomAopNotOpen;
    if (!rc) {
        rc = qcom_qmp_send(&q, text) == QcomQmpSending && wait_open(&q, way, TAKE_MS) ? QcomAopTaken : QcomAopNotTaken;
        if (rc) qcom_qmp_abandon(&q);
    }
    give();
    return rc;
}

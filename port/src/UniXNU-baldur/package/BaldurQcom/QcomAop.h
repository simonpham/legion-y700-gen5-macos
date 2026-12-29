/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* One line of text at a time to the always-on processor (AOP). There is one mailbox (QcomQmp.h) and more than one driver with something to say: the sound
 * driver when its processor starts and ends, the GPU's before its first start. So whoever speaks takes the turn first. */
#ifndef QCOM_AOP_H
#define QCOM_AOP_H
#include <stdint.h>
#include "QcomQmp.h"
#ifdef __cplusplus
extern "C" {
#endif

#define QCOM_AOP_RAM_PA 0x0c300000ull       /* power-controller@c300000, qcom,aoss-qmp */
#define QCOM_AOP_RAM_BYTES 0x400u
#define QCOM_AOP_BELL_PA 0x01106000ull      /* qcom,ipcc@1106000: the application processor's page */
#define QCOM_AOP_BELL_BYTES 0x1000u

/* The caller's own view of both, and how it sleeps for a millisecond. */
typedef struct {
    volatile uint32_t *ram, *bell;
    void (*pause)(void);
} QcomAopWay;

enum {QcomAopTaken = 0, QcomAopNotOpen = -10, QcomAopNotTaken = -11, QcomAopNoTurn = -12};

/* The handshake, if nobody has done it yet. QcomAopTaken: open. */
int qcom_aop_open(const QcomAopWay *way);
/* QcomAopTaken: the AOP has read it. */
int qcom_aop_tell(const QcomAopWay *way, const char *text);

#ifdef __cplusplus
}
#endif
#endif

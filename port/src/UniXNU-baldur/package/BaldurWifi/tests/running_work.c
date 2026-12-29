// SPDX-License-Identifier: BSD-2-Clause-Patent
/* The core's works (shim/src/lx_rt.c with core/0025) on a pretended clock. All of them share one thread. A work that waits for the firmware lets the
 * others run meanwhile, and one of those, the recovery, cancels the one that waits. That stopped the whole radio for good. */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "lx_plat.h"
#include <linux/workqueue.h>

static u64 ticks;
static unsigned halted;
static u64 now(void) { return ticks; }
static u64 now_ns(void) { return ticks * 1000000ULL; }
static void sleep_ms(unsigned ms) { ticks += ms; }
static void busy_us(unsigned us) { ticks += us / 1000; }
static void poll(void) {}
static void line(int level, const char *text) { (void)level; (void)text; }
static void halt(void) { halted = 1; puts("FAILED: the radio's worker has stopped for good"); exit(1); }
static int no_file(const char *name, const u8 **data, size_t *len) { (void)name; (void)data; (void)len; return -ENOENT; }
static const struct lx_platform platform = {
  .now_ms = now, .sleep_ms = sleep_ms, .poll = poll, .log = line, .halt = halt, .alloc = malloc, .free = free, .fw_get = no_file,
  .now_ns = now_ns, .boottime_ns = now_ns, .busy_delay_us = busy_us,
};

static struct work_struct waits, recovery, itself, after;
static struct delayed_work later;
static unsigned waited, recovered, own, own_later, went_on;
static void wait_for_firmware(struct work_struct *work) {
  (void)work;
  for (unsigned i = 0; i < 20 && !recovered; i++) lx_delay_ms(5);       /* the others run here */
  assert(recovered == 1); waited++;
}
static void recover(struct work_struct *work) { (void)work; assert(!cancel_work_sync(&waits)); assert(!waited); recovered++; }
static void cancels_itself(struct work_struct *work) { assert(!cancel_work_sync(work)); own++; }
static void cancels_itself_later(struct work_struct *work) {
  assert(!cancel_delayed_work_sync(container_of(work, struct delayed_work, work))); own_later++;
}
static void goes_on(struct work_struct *work) { (void)work; went_on++; }

int main(void) {
  lx_plat = &platform; lx_root_init();
  INIT_WORK(&waits, wait_for_firmware); INIT_WORK(&recovery, recover); INIT_WORK(&itself, cancels_itself); INIT_WORK(&after, goes_on);
  INIT_DELAYED_WORK(&later, cancels_itself_later);
  schedule_work(&waits); schedule_work(&recovery);
  for (unsigned i = 0; i < 50; i++) lx_pump();
  assert(waited == 1 && recovered == 1);
  schedule_work(&itself); schedule_delayed_work(&later, 0); schedule_work(&after);
  for (unsigned i = 0; i < 50; i++) { ticks++; lx_pump(); }
  assert(own == 1 && own_later == 1 && went_on == 1 && !halted);
  /* One that only waits its turn is still taken away, and says so. */
  schedule_work(&after); assert(cancel_work_sync(&after)); lx_pump(); assert(went_on == 1);
  puts("works: one that runs may be cancelled by what it waits for, or by itself, and the worker goes on");
  return 0;
}

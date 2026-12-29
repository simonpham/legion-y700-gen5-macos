// SPDX-License-Identifier: BSD-2-Clause-Patent
// The supplicant leaves (macOS restarts) while one of the driver's tasks waits for the chip: the core's nw_control.c with our core/0009, on the core's own
// runtime. Closing the interface cancels that task and waits for its end, which on Linux it can, from the program's side. With one thread the
// request must not run inside the task: the core stopped there for good ("bug at lx_rt.c:249", logs 23, 24, 31, 44).
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lx_os.h"
#include "lx_plat.h"
#include "nw_control_endpoint.h"

static uint64_t ticks = 1000, session;
static unsigned sent, requests, closes, inside, task_done;
static bool in_task, credit;
static uint64_t now(void) { return ticks; }
static void sleep_ms(unsigned ms) { ticks += ms; }
// What the board's poll calls, inside every wait too: the line itself out of the core's nw_wifi.c.
static void nw_mainline_poll(void) {}
#include "nw_wifi_poll.inc"
static void say(int level, const char *line) { (void)level; puts(line); }
static void halt(void) { puts("the core stopped"); exit(1); }
static const struct lx_platform platform = { .now_ms = now, .sleep_ms = sleep_ms, .poll = nw_wifi_poll, .alloc = malloc, .free = free, .log = say, .halt = halt };
static wait_queue_head_t credits;
static struct work_struct channels;

// As ath12k_regd_update_chan_list_work: a command to the chip that waits for a free slot, up to three seconds.
static void send_channels(struct work_struct *work)
{
    (void)work; in_task = true;
    wait_event_timeout(credits, credit, 3000);
    assert(credit); in_task = false; task_done++;
}
static void chip_answers(struct work_struct *work) { (void)work; credit = true; }
static struct delayed_work chip, leave;

static int deliver(void *context, uint64_t id, const void *bytes, size_t length) { (void)context; (void)id; (void)bytes; (void)length; sent++; return NW_CONTROL_SEND_OK; }
static void wake(void *context) { (void)context; }
static int request(void *context, uint64_t id, const struct nw_control_view *view, struct nw_control_builder *answer)
{
    (void)context; (void)id; (void)view; (void)answer; requests++; inside += in_task; return 0;
}
static void closed(void *context, uint64_t id)                      // as nw_cfg80211_control.c: dev_close, and ath12k_mac_stop below it
{
    (void)context; (void)id; closes++; inside += in_task; cancel_work_sync(&channels);
}
static int copy(void *context, void *to, size_t length) { memcpy(to, context, length); return 0; }
static uint8_t ask[256]; static size_t question;
static void ask_and_leave(struct work_struct *work)                 // from another thread in the kernel, in the middle of the task's wait
{
    (void)work; assert(in_task && !nw_wifi_control_receive(session, question, copy, ask)); nw_wifi_control_detach(session);
}
static void loop(unsigned ms) { for (unsigned i = 0; i < ms; i++) { ticks++; nw_wifi_control_poll(); lx_pump(); } }

int main(void)
{
    lx_plat = &platform; lx_irq_polling(0); init_waitqueue_head(&credits); INIT_WORK(&channels, send_channels); INIT_DELAYED_WORK(&chip, chip_answers); INIT_DELAYED_WORK(&leave, ask_and_leave);
    struct nw_control_transport transport = { .send = deliver, .wake = wake };
    struct nw_control_dispatch handlers = { .request = request, .closed = closed };
    assert(!nw_wifi_control_transport_set(&transport) && !nw_wifi_control_bind(&handlers) && !nw_wifi_control_attach(&session));
    loop(2);
    uint8_t bytes[256]; struct nw_control_builder b;
    assert(!nw_control_begin(&b, bytes, sizeof bytes, NW_CONTROL_REQUEST, NW_CONTROL_INFO, 1, session, 0, 0));
    assert(!nw_wifi_control_receive(session, b.length, copy, bytes)); loop(2);
    assert(requests == 1 && sent == 1 && !nw_wifi_control_pending());   // the usual way: asked, answered

    // Gone, with a task before it in the list that will wait for the chip.
    queue_work(system_wq, &channels); queue_delayed_work(system_wq, &chip, 80); credit = false;
    nw_wifi_control_detach(session); loop(200);
    assert(closes == 1 && !inside && !nw_wifi_control_pending());

    // Back, and it asks and goes while the task waits: both when the task is through.
    assert(!nw_wifi_control_attach(&session)); loop(2); requests = sent = task_done = 0;
    assert(!nw_control_begin(&b, bytes, sizeof bytes, NW_CONTROL_REQUEST, NW_CONTROL_INFO, 2, session, 0, 0)); question = b.length; memcpy(ask, bytes, sizeof ask);
    queue_work(system_wq, &channels); queue_delayed_work(system_wq, &leave, 40); queue_delayed_work(system_wq, &chip, 80); credit = false; loop(200);
    assert(task_done == 1 && closes == 2 && !inside && !nw_wifi_control_pending());
    nw_wifi_control_shutdown();
    puts("requests of a program: between the driver's tasks, never inside one; passed");
    return 0;
}

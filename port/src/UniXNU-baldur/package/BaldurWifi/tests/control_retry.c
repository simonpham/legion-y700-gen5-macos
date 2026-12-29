// SPDX-License-Identifier: BSD-2-Clause-Patent
// A message to the supplicant that finds no memory (the core's nw_control.c with our core/0008, on the core's own runtime): nobody says when there is some
// again, and it must arrive all the same, in its order, without asking all the time meanwhile.
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "lx_plat.h"
#include "nw_control_endpoint.h"

static uint64_t ticks = 1000, session;
static unsigned tries, taken, order[8];
static bool memory;
static uint64_t now(void) { return ticks; }
static void sleep_ms(unsigned ms) { ticks += ms; }
static void nothing(void) {}
static void say(int level, const char *line) { (void)level; (void)line; }
static void halt(void) { abort(); }
static const struct lx_platform platform = { .now_ms = now, .sleep_ms = sleep_ms, .poll = nothing, .alloc = malloc, .free = free, .log = say, .halt = halt };
static int deliver(void *context, uint64_t id, const void *bytes, size_t length)
{
    (void)context; assert(id == session); tries++;
    if (!memory) return NW_CONTROL_SEND_AGAIN;
    struct nw_control_view view; assert(!nw_control_decode(bytes, length, &view));
    order[taken++] = view.header.generation; return NW_CONTROL_SEND_OK;
}
static void wake(void *context) { (void)context; }
static int request(void *context, uint64_t id, const struct nw_control_view *view, struct nw_control_builder *reply) { (void)context; (void)id; (void)view; (void)reply; return 0; }
static void run(unsigned ms) { for (unsigned i = 0; i < ms; i++) { ticks++; nw_wifi_control_poll(); lx_pump(); } }
static void event(unsigned number)
{
    uint8_t bytes[256]; struct nw_control_builder b;
    assert(!nw_control_begin(&b, bytes, sizeof bytes, NW_CONTROL_EVENT, NW_CONTROL_RX_EAPOL, 0, session, number, 0));
    assert(!nw_wifi_control_publish(session, b.bytes, b.length));
}
int main(void)
{
    lx_plat = &platform; lx_irq_polling(0);
    struct nw_control_transport transport = { .send = deliver, .wake = wake };
    struct nw_control_dispatch handlers = { .request = request };
    assert(!nw_wifi_control_transport_set(&transport) && !nw_wifi_control_bind(&handlers) && !nw_wifi_control_attach(&session));
    event(1); event(2); run(10000);
    assert(!taken && tries >= 5 && tries <= 20);                    // ten seconds without memory: asked, but not all the time
    memory = true; run(1100);
    assert(taken == 2 && order[0] == 1 && order[1] == 2);           // both there, a second later at most, and in their order
    memory = false; event(3); run(5); memory = true; run(40);
    assert(taken == 3 && order[2] == 3);                            // a short moment costs a short moment
    tries = 0; run(5000); assert(!tries);                           // nothing to send: nothing asked
    memory = false; event(4); run(5); nw_wifi_control_shutdown(); run(3000);
    puts("messages without memory: sent again, in order; passed");
    return 0;
}

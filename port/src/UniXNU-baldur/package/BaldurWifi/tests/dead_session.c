// SPDX-License-Identifier: BSD-2-Clause-Patent
// The supplicant's side of the control channel (the module's userspace/nw_control_client.c with our patches): which refused message means that the
// session is over. Only then does the supplicant end, and launchd starts it anew with a new session.
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>
#include "nw_control_client.h"

static int refusal;
ssize_t refuse(int fd, const void *bytes, size_t length, int flags)
{
    (void)fd, (void)bytes, (void)length, (void)flags;
    errno = refusal;
    return -1;
}
static int failedAfter(int why)
{
    int sockets[2];
    assert(!socketpair(AF_UNIX, SOCK_DGRAM, 0, sockets));
    struct nw_control_client *client = nw_control_client_from_fd(sockets[0], 17);
    assert(client);
    uint8_t bytes[128];
    struct nw_control_builder request;
    struct nw_control_view reply;
    refusal = why;
    assert(!nw_control_client_begin(client, &request, bytes, sizeof bytes, NW_CONTROL_INFO));
    assert(nw_control_client_exchange(client, &request, &reply, 20) == -1 && errno == why);
    const int failed = nw_control_client_failed(client);
    // What the supplicant sees next: a dead session refuses at once, a live one takes the next message.
    assert((nw_control_client_begin(client, &request, bytes, sizeof bytes, NW_CONTROL_INFO) != 0) == failed);
    nw_control_client_close(client);
    close(sockets[1]);
    return failed;
}
/* The kernel's message that is none (endLostSession): seen while waiting for news, it ends the session, too. */
static void endedByTheKernel(void)
{
    int sockets[2];
    assert(!socketpair(AF_UNIX, SOCK_DGRAM, 0, sockets) && !fcntl(sockets[0], F_SETFL, O_NONBLOCK));
    struct nw_control_client *client = nw_control_client_from_fd(sockets[0], 17);
    struct nw_control_packet *packet;
    struct nw_control_view view;
    assert(client && nw_control_client_event(client, &packet, &view) == 0 && !nw_control_client_failed(client));
    const uint8_t none = 0;
    assert(write(sockets[1], &none, sizeof none) == 1);
    assert(nw_control_client_event(client, &packet, &view) == -1 && nw_control_client_failed(client));
    nw_control_client_close(client);
    close(sockets[1]);
}
int main(void)
{
    endedByTheKernel();
    const int over[] = {ENXIO, ESTALE, ENOTCONN, EPIPE, ECONNRESET, EBADF, EIO}, once[] = {EAGAIN, ENOBUFS, ENOMEM, EINVAL, EMSGSIZE};
    for (unsigned i = 0; i < sizeof over / sizeof *over; ++i) assert(failedAfter(over[i]));
    for (unsigned i = 0; i < sizeof once / sizeof *once; ++i) assert(!failedAfter(once[i]));
    puts("dead session: passed");
    return 0;
}

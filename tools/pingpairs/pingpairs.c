// tools/pingpairs: ICMPv6 echo requests right behind each other, so that they wait together and the driver can put them into one frame (backlog item 73).
// usage: pingpairs IFACE ADDRESS AT_ONCE ROUNDS PAUSE_MS BYTES...   prints for every size how many came back. Needs no root (a datagram ICMP socket).
#include <arpa/inet.h>
#include <net/if.h>
#include <netinet/icmp6.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc < 7) { puts("usage: pingpairs IFACE ADDRESS AT_ONCE ROUNDS PAUSE_MS BYTES..."); return 2; }
    struct sockaddr_in6 to = {.sin6_len = sizeof to, .sin6_family = AF_INET6};
    if (inet_pton(AF_INET6, argv[2], &to.sin6_addr) != 1 || !(to.sin6_scope_id = if_nametoindex(argv[1]))) { puts("no such address or interface"); return 2; }
    const int s = socket(AF_INET6, SOCK_DGRAM, IPPROTO_ICMPV6), once = atoi(argv[3]), rounds = atoi(argv[4]), rest = atoi(argv[5]), sizes = argc - 6;
    if (s < 0 || sizes > 16) { perror("socket"); return 1; }
    const unsigned scope = to.sin6_scope_id;
    const int yes = 1;                                  // SO_RECV_ANYIF: without it macOS keeps what comes in on awdl0 from the program
    if (setsockopt(s, SOL_SOCKET, 0x1104, &yes, sizeof yes) || setsockopt(s, IPPROTO_IPV6, IPV6_BOUND_IF, &scope, sizeof scope)) perror("socket's interface");
    int sent[16] = {0}, back[16] = {0}, failed = 0;
    static unsigned char out[2048], in[2048];
    const unsigned short id = (unsigned short)getpid();
    for (int r = 0; r < rounds; ++r)
        for (int k = 0; k < sizes; ++k) {
            const size_t bytes = (size_t)atoi(argv[6 + k]);
            if (bytes > 1452) continue;
            for (int i = 0; i < once; ++i) {
                struct icmp6_hdr *h = (struct icmp6_hdr *)out;
                memset(h, 0, sizeof *h);
                h->icmp6_type = ICMP6_ECHO_REQUEST; h->icmp6_id = id; h->icmp6_seq = htons((unsigned short)(k << 12 | ((r * once + i) & 0xfff)));
                if (sendto(s, out, sizeof *h + bytes, 0, (struct sockaddr *)&to, sizeof to) < 0) ++failed; else ++sent[k];
            }
            const uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)rest * 1000000u;
            for (uint64_t now; (now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) < end;) {
                struct pollfd p = {.fd = s, .events = POLLIN};
                if (poll(&p, 1, (int)((end - now) / 1000000u) + 1) != 1) continue;
                const ssize_t n = recv(s, in, sizeof in, 0);
                const struct icmp6_hdr *h = (const struct icmp6_hdr *)in;
                if (n >= (ssize_t)sizeof *h && h->icmp6_type == ICMP6_ECHO_REPLY && (ntohs(h->icmp6_seq) >> 12) < sizes) ++back[ntohs(h->icmp6_seq) >> 12];
            }
        }
    for (int k = 0; k < sizes; ++k) printf("%5s bytes, %d at once: %3d of %3d back\n", argv[6 + k], once, back[k], sent[k]);
    if (failed) printf("%d not taken by macOS\n", failed);
    return 0;
}

/* A loopback peer which never reads eventually fills the sender's socket
   buffer. Cancel the first queued write and wait for the host acknowledgement. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../../src/runtime/runtime_io_abi.h"

extern uint64_t gs_uv_backend_token(void);
extern const char *uv_version_string(void);
static int seen[4];
static int64_t result[4];
static void check(int ok, const char *why) { if (!ok) { fprintf(stderr, "%s\n", why); exit(2); } }
static void finished(uint64_t domain, uint64_t job, uint64_t serial, int64_t n) {
    check(domain == 1 && job == serial && job >= 1 && job <= 3 && !seen[job], "one acknowledgement");
    seen[job] = 1;
    result[job] = n;
}
int main(void) {
    const gs_io_driver *d = (const gs_io_driver *)(uintptr_t)gs_uv_backend_token();
    void *loop = d->open_loop(finished), *request = NULL;
    check(loop != NULL, "loop");
    gs_net_operation listener = {0}, server = {0}, client = {0}, write = {0};
    listener.kind = GS_NET_LISTEN;
    listener.backlog = 4;
    listener.address.family = 4;
    listener.address.bytes[0] = 127;
    listener.address.bytes[3] = 1;
    check(d->net->start(loop, 1, 0, 0, &listener, &request) == 0 && !request, "listen");
    check(d->net->local_address(listener.acquired, &client.address) == 0 && client.address.port, "bound port");
    server.kind = GS_NET_ACCEPT;
    server.socket = listener.acquired;
    check(d->net->start(loop, 1, 1, 1, &server, &request) == 0 && request, "pending accept");
    client.kind = GS_NET_CONNECT;
    request = NULL;
    check(d->net->start(loop, 1, 2, 2, &client, &request) == 0 && request, "pending connect");
    while (!seen[1] || !seen[2]) d->poll(loop, -1);
    check(result[1] == 0 && result[2] == 0 && server.acquired && client.acquired, "connected endpoints");

    unsigned char data[4096] = {0};
    gs_net_operation read = {0};
    read.kind = GS_NET_READ;
    read.socket = client.acquired;
    read.bytes = data;
    read.size = sizeof data;
    request = NULL;
    check(d->net->start(loop, 1, 3, 3, &read, &request) == 0 && request, "pending read");
    d->cancel(request);
    while (!seen[3]) d->poll(loop, -1);
    check(result[3] < 0, "cancelled read acknowledged");
    seen[3] = 0;
    write.kind = GS_NET_WRITE;
    write.socket = client.acquired;
    write.bytes = data;
    write.size = sizeof data;
    size_t sent = 0;
    request = NULL;
    while (!request && sent < 128 * 1024 * 1024) {
        int64_t n = d->net->start(loop, 1, 3, 3, &write, &request);
        check(n >= 0 && n <= sizeof data && write.committed && (n || request), "positive progress or submitted write");
        sent += (size_t)n;
    }
    check(request && !seen[3], "unread peer applied backpressure");
    d->cancel(request);
    while (!seen[3]) d->poll(loop, -1);
    check(result[3] >= 0 ? (result[3] == sizeof data && !write.unknown_progress) : write.unknown_progress,
          "cancelled committed write reports completed bytes or unknown progress");
    d->net->close(client.acquired);
    d->net->close(server.acquired);
    d->net->close(listener.acquired);
    d->close_loop(loop);
    puts("queued write cancellation and physical close verified");
    printf("libuv %s\n", uv_version_string());
    return 0;
}

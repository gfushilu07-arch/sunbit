/* Link this driver to the emitted program to arrange write completion after
   cancellation. It neither sends traffic nor needs a system network library. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "../../src/runtime/runtime_io_abi.h"

static gs_io_completion complete;
static uint64_t domain, job, serial;
static gs_net_operation *pending;
static int cancelled, live;

static void *start(gs_io_completion cb) { complete = cb; return &live; }
static void stop(void *host) { if (host != &live || live || pending) abort(); }
static void close_peer(void *socket) { if (socket != &live || !live || pending) abort(); live = 0; }
static void cancel(void *req) { if (!pending || req != pending || cancelled) abort(); cancelled = 1; }
static void poll(void *host, int64_t timeout) {
    (void)host;
    if (!pending || !cancelled) { if (timeout < 0) abort(); return; }
    if (memcmp(pending->bytes, "abcd", 4)) abort();
    int unknown = getenv("SUNBIT_TEST_WRITE_UNKNOWN") != NULL;
    pending->unknown_progress = (uint8_t)unknown;
    pending = NULL;
    complete(domain, job, serial, unknown ? -55 : 2);
    complete(domain, job, serial, -99); /* Same wait receives one result. */
}
static int64_t submit(void *host, uint64_t d, uint64_t j, uint64_t n, gs_net_operation *op, void **req) {
    if (host != &live) abort();
    if (op->kind == GS_NET_CONNECT && !live) { op->acquired = &live; live = 1; return 0; }
    if (op->kind != GS_NET_WRITE || !live || pending) abort();
    pending = op;
    *req = op;
    domain = d; job = j; serial = n;
    op->committed = 1;
    cancelled = 0;
    return 0;
}
static const gs_net_driver network = { submit, NULL, close_peer };
uint64_t gs_uv_backend_token(void) {
    static const gs_io_driver driver = { start, stop, poll, NULL, cancel, NULL, &network };
    return (uint64_t)(uintptr_t)&driver;
}

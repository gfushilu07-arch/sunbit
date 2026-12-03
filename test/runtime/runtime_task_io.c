/* Drive completion, cancellation acknowledgement and stale notifications
   separately. An operating system cannot reliably force these orders. */
#define GS_SEPARATE_RUNTIME 1
#define GS_RUNTIME_OBJECT 1
#define GS_NEED_THREADS 1
#include "../../src/runtime/runtime.h"
#include "../../src/runtime/runtime_impl.h"
#include "../../src/runtime/runtime_threads.h"
#include "../../src/runtime/runtime_ext.h"
#include "../../src/runtime/runtime_os.h"
#include "../../src/runtime/runtime_io_abi.h"
#include "../../src/runtime/runtime_tasks.h"
#include "../../src/runtime/runtime_task_calls.h"
#include "../../src/runtime/runtime_channels.h"
#include "../../src/runtime/runtime_task_io.h"

static void check(int yes, const char *msg) {
    if (!yes) { fprintf(stderr, "host I/O: %s\n", msg); exit(2); }
}
typedef struct { uint64_t domain, job, serial; } ticket;
static ticket current, previous;
static gs_io_completion notify;
static unsigned char *buffer;
static int pending, cancels, closes, completes, drops;
static int64_t timeout_seen;
static FILE *file;

static void *open_host(gs_io_completion callback) { notify = callback; return &current; }
static void close_host(void *host) { check(host == &current && !pending, "drain before close"); ++closes; }
static int submit(void *host, uint64_t domain, uint64_t job, uint64_t serial, int fd,
                  int64_t offset, unsigned char *out, unsigned size, void **req) {
    check(host == &current && fd >= 0 && !pending && size == 1 && offset == 0, "submit");
    previous = current;
    current.domain = domain;
    current.job = job;
    current.serial = serial;
    buffer = out;
    pending = 1;
    *req = &current;
    return 0;
}
static void finish(void) {
    check(pending, "one completion");
    pending = 0;
    *buffer = 42;
    ++completes;
    notify(current.domain, current.job, current.serial, 1);
}
static void poll_host(void *host, int64_t timeout) {
    check(host == &current, "owner loop");
    timeout_seen = timeout;
    if (timeout != 0) finish();
}
static void cancel(void *request) {
    check(request == &current && pending, "cancel an outstanding operation");
    ++cancels;
}
static const gs_io_driver driver = { open_host, close_host, poll_host, submit, cancel };
static void start(void) { gs_io_read_begin((uint64_t)(uintptr_t)&driver, (uint64_t)(uintptr_t)file, 0, 1); }

static void child(uint64_t job, int64_t mode, int64_t sp, const gs_loc *at) {
    (void)sp; (void)at;
    if (mode == 2) {
        check(!pending && completes == 4 && cancels == 1, "child cleanup after acknowledgement");
        check(!fclose(file), "close borrowed file");
        file = NULL;
        ++drops;
        gs_task_finish(2, 0);
    } else {
        start();
        gs_io_park(job);
    }
}

int main(void) {
    unsigned char out[4096];
    file = tmpfile();
    check(file && gs_task_enter(1), "first root");
    uint64_t root = gs_task_next(), group = gs_task_group_open();
    start();
    finish(); /* Notification arrives before the caller parks. */
    gs_io_park(root);
    check(gs_task_next() == root && !gs_tasks.head && gs_io_read_take(out) == 1 && out[0] == 42, "early delivery");
    start();
    gs_io_park(root);
    notify(previous.domain, previous.job, previous.serial, 9);
    check(!gs_tasks.head && gs_tasks.io_pending == 1, "previous wait cannot wake new wait");
    finish();
    notify(current.domain, current.job, current.serial, 17);
    check(gs_task_next() == root && !gs_tasks.head && gs_io_read_take(out) == 1, "one delivery");
    gs_task_set_deadline(group, gs_task_after_ms(10000));
    start();
    gs_io_park(root);
    check(gs_task_next() == root && timeout_seen > 0 && timeout_seen <= 10000, "bounded host poll");
    check(gs_io_read_take(out) == 1, "completion before deadline");
    uint64_t worker = gs_task_spawn(group, NULL);
    gs_task_bind_callback(worker, child);
    gs_task_requeue();
    check(gs_task_next() == worker, "child scheduled");
    gs_task_drive_current(0, NULL);
    check(pending && gs_task_next() == root, "parent resumes independently");
    gs_task_drain_close(group, 0, NULL);
    check(drops == 1 && !gs_tasks.io_pending, "group left after child cleanup");
    gs_task_leave();
    check(closes == 1, "host closed");
    check(gs_task_enter(0), "next root");
    root = gs_task_next();
    file = tmpfile();
    check(file != NULL, "new file");
    start();
    gs_io_park(root);
    notify(previous.domain, previous.job, previous.serial, 21);
    check(!gs_tasks.head && gs_tasks.io_pending == 1, "retired root");
    gs_task_leave();
    check(cancels == 2 && closes == 2 && completes == 5, "shutdown acknowledgement");
    fclose(file);
    puts("host request lifetime verified");
    return 0;
}

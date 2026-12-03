/* A stale scheduler ticket and a live one can have the same slot index.
   A language program cannot construct these tickets, so exercise the
   backend boundary directly, including after a new root has started. */
#define GS_SEPARATE_RUNTIME 1
#define GS_RUNTIME_OBJECT 1
#define GS_NEED_THREADS 1
#include "../../src/runtime/runtime.h"
#include "../../src/runtime/runtime_impl.h"
#include "../../src/runtime/runtime_threads.h"
#include "../../src/runtime/runtime_ext.h"
#include "../../src/runtime/runtime_os.h"
#include "../../src/runtime/runtime_tasks.h"

static void check(int ok, const char *what) {
    if (!ok) { fprintf(stderr, "task slot check failed: %s\n", what); exit(2); }
}

static void complete(uint64_t id, int64_t mode, int64_t sp, const gs_loc *at) {
    (void)sp;
    (void)at;
    check(mode == 1, "fresh job entered normally");
    gs_task_save_bytes(id, &id, sizeof id);
    gs_task_finish(0, 0);
}

enum { tree_depth = 192 };
static int entered, dropped, closing;

static void branch(uint64_t id, int64_t mode, int64_t sp, const gs_loc *at) {
    if (mode == 2) {
        uint64_t group;
        check(!closing, "dropping an ancestor does not nest a child callback");
        closing = 1;
        gs_task_take_bytes(id, &group, sizeof group);
        if (group) gs_task_drain_close(group, sp, at);
        closing = 0;
        ++dropped;
        gs_task_finish(2, 0);
        return;
    }
    uint64_t group = 0;
    if (++entered < tree_depth) {
        group = gs_task_group_open();
        uint64_t child = gs_task_spawn(group);
        check(child != 0, "descendant admitted");
        gs_task_bind_callback(child, branch);
    }
    gs_task_save_bytes(id, &group, sizeof group);
    if (group) gs_task_wait(group);
    else gs_task_requeue();
}

/* Drive demand separately from completion. On the second incarnation the
   consumer closes with an item still queued, as a cancelled consumer can. */
static void stream_tick(uint64_t id, int64_t mode, int64_t sp, const gs_loc *at) {
    (void)sp;
    (void)at;
    if (mode == 2) { gs_task_finish(2, 0); return; }
    gs_task_save_item(id, &id, sizeof id);
    gs_task_deliver_item(id);
}

static void stream_slots(void) {
    check(gs_task_enter(1), "stream budget");
    uint64_t root = gs_task_next(), group = gs_task_group_open(), old = 0;
    for (int i = 0; i < 2; ++i) {
        uint64_t id = gs_task_stream(group);
        check(id && !gs_tasks.head, "registering a stream runs no producer");
        if (old) check((uint32_t)id == (uint32_t)old && !gs_task_request_cancel(old), "old stream ticket retired");
        gs_task_bind_callback(id, stream_tick);
        for (int n = 0; n < 2; ++n) {
            gs_task_stream_wait(id, 0);
            check(gs_task_next() == id, "one producer admitted by demand");
            gs_task_drive_current(0, NULL);
            check(gs_task_next() == root && !gs_tasks.head, "one item wakes one consumer");
            if (!i || !n) {
                uint64_t item = 0;
                gs_task_take_item(id, &item, sizeof item);
                check(item == id, "item belongs to current stream");
            }
        }
        gs_task_stream_wait(id, 1);
        check(gs_task_next() == id, "close schedules cleanup");
        gs_task_drive_current(0, NULL);
        check(gs_task_next() == root && !gs_task_cancelled(), "close preserves consumer");
        gs_task_release_stream(id);
        old = id;
    }
    gs_task_stream_wait(old, 0);
    check(gs_task_next() == root && gs_task_error() == GS_TASK_CLOSED, "retired stream cannot wake new occupant");
    gs_task_drain_close(group, 0, NULL);
    gs_task_leave();
}

static void selection_lifetime(void) {
    uint64_t retired_domain = 0;
    for (int run = 0; run < 2; ++run) {
        check(gs_task_enter(1), "selection root");
        gs_task_use_virtual_clock();
        uint64_t root = gs_task_next(), group = gs_task_group_open();
        uint64_t domain = gs_task_domain(), child = gs_task_spawn(group);
        gs_task_bind_callback(child, complete);
        check(gs_task_select_begin(2), "two readiness registrations");
        gs_task_select_add(0, GS_READY_TIMER, domain, 0, 40);
        gs_task_select_add(1, GS_READY_FINISHED, domain, child, 0);
        gs_task_select_wait(root);
        check(gs_task_next() == child, "watch leaves an already runnable child alone");
        gs_task_drive_current(0, NULL);
        check(gs_task_next() == root && gs_task_select_result() == 1, "completed observation wins");
        check(!gs_tasks.first_timer && !gs_task_lookup(root)->selection.choices, "retired losing registrations");
        uint64_t result;
        gs_task_take_bytes(child, &result, sizeof result);
        check(result == child, "observing completion preserved result");
        if (run) {
            check(domain != retired_domain, "executor domains differ");
            check(gs_task_select_begin(2), "invalid and ready observations");
            gs_task_select_add(0, GS_READY_TIMER, domain, 0, 0);
            gs_task_select_add(1, GS_READY_FINISHED, retired_domain, child, 0);
            gs_task_select_wait(root);
            check(gs_task_next() == root && gs_task_failed() && gs_task_error() == GS_TASK_CLOSED,
                  "stale observer rejected even when another choice is ready");
        }
        gs_task_drain_close(group, 0, NULL);
        gs_task_leave();
        retired_domain = domain;
    }
}

int main(void) {
    selection_lifetime();
    stream_slots();
    uint64_t previous = 0;
    for (int run = 0; run < 2; ++run) {
        check(gs_task_enter(1), "root admitted");
        uint64_t root = gs_task_next(), group = gs_task_group_open();
        check(root && group, "root and group live");
        for (int i = 0; i < 3; ++i) {
            uint64_t id = gs_task_spawn(group), result = 0;
            check(id != 0, "capacity available after claim");
            if (previous) {
                check((uint32_t)id == (uint32_t)previous && id != previous, "new slot generation");
                check(!gs_task_request_cancel(previous), "stale request ignored");
            }
            gs_task_bind_callback(id, complete);
            gs_task_wait(id);
            check(gs_task_next() == id, "one ready child");
            gs_task_drive_current(0, NULL);
            check(gs_task_next() == root && !gs_task_cancelled(), "one wakeup");
            gs_task_take_bytes(id, &result, sizeof result);
            check(result == id && !gs_task_lookup(id), "consumed result retires ticket");
            previous = id;
        }
        gs_task_wait(previous);
        check(gs_task_next() == root && gs_task_failed() && gs_task_error() == GS_TASK_CLOSED,
              "stale wait leaves the task with a closed error");
        gs_task_drain_close(group, 0, NULL);
        gs_task_leave();
    }
    check(gs_task_enter(tree_depth), "tree admitted");
    uint64_t root = gs_task_next(), group = gs_task_group_open();
    gs_task_bind_callback(gs_task_spawn(group), branch);
    gs_task_requeue();
    for (;;) {
        uint64_t id = gs_task_next();
        check(id != 0, "tree has work");
        if (id == root) {
            if (entered == tree_depth) break;
            gs_task_requeue();
        } else gs_task_drive_current(0, NULL);
    }
    gs_task_drain_close(group, 0, NULL);
    check(dropped == tree_depth && !gs_tasks.jobs && !gs_tasks.head, "entire tree drained once");
    gs_task_leave();
    puts("task slot generations and wakeups verified");
    return 0;
}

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
static int file_closes;
static uint64_t previous_close, last_close;
static int count_fclose(FILE *f) {
    ++file_closes;
    previous_close = last_close;
    last_close = (uint64_t)(uintptr_t)f;
    return fclose(f);
}
#define fclose count_fclose
#include "../../src/runtime/runtime_os.h"
#undef fclose
#include "../../src/runtime/runtime_io_abi.h"
#include "../../src/runtime/runtime_tasks.h"
#include "../../src/runtime/runtime_task_calls.h"
#include "../../src/runtime/runtime_channels.h"
#include "../../src/runtime/runtime_task_io.h"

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
        uint64_t child = gs_task_spawn(group, NULL);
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
        uint64_t id = gs_task_stream(group, NULL);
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
        uint64_t domain = gs_task_domain(), child = gs_task_spawn(group, NULL);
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

static void channel_requests(void) {
    check(gs_task_enter(1), "channel root");
    uint64_t root = gs_task_next(), domain = gs_task_domain(), rx = 0;
    uint64_t tx = gs_channel_open(1, sizeof(int64_t), &rx);
    check(tx && rx && !gs_channel_clone(domain + 1, tx, 1), "foreign endpoint rejected");
    gs_task_leave();

    check(gs_task_enter(1), "new channel root");
    root = gs_task_next();
    domain = gs_task_domain();
    tx = gs_channel_open(1, sizeof(int64_t), &rx);
    int64_t first = 20, second = 22, received = 0;
    gs_channel_stage_send(domain, tx, &first, sizeof first);
    gs_channel_park(root);
    check(gs_task_next() == root && gs_channel_delivered(), "buffered first item");
    uint64_t group = gs_task_group_open(), child = gs_task_spawn(group, NULL);
    gs_channel_stage_send(domain, tx, &second, sizeof second);
    gs_channel_park(root);
    check(gs_task_lookup(root)->transfer.linked && gs_task_next() == child, "full ring parks sender");
    gs_channel_stage_recv(domain, rx, sizeof received);
    gs_channel_park(child);
    check(gs_task_next() == child && gs_channel_delivered(), "receive committed");
    gs_channel_take(&received, sizeof received);
    check(received == first && !gs_task_lookup(root)->transfer.linked, "oldest sender committed into freed slot");
    gs_task_finish(0, 0);
    check(gs_task_next() == root && gs_channel_delivered(), "one wake for a committed send");
    gs_channel_close(domain, tx, 1);
    gs_channel_stage_recv(domain, rx, sizeof received);
    gs_channel_park(root);
    check(gs_task_next() == root && gs_channel_delivered(), "buffer remains after final sender close");
    gs_channel_take(&received, sizeof received);
    check(received == second && gs_channel_readable(rx) == 1, "end-of-channel is readable");
    gs_channel_close(domain, rx, 0);
    check(gs_channel_readable(rx) < 0, "retired observation cannot alias a new endpoint");
    gs_task_drain_close(group, 0, NULL);
    gs_task_leave();

    check(gs_task_enter(0), "cancel pending receive");
    root = gs_task_next();
    domain = gs_task_domain();
    tx = gs_channel_open(1, sizeof received, &rx);
    gs_channel_stage_recv(domain, rx, sizeof received);
    gs_channel_park(root);
    gs_task_slot *waiting = gs_task_lookup(root);
    check(waiting->state == GS_TASK_WAITING && waiting->transfer.linked, "receiver waits without polling");
    gs_task_cancel_job(waiting, GS_CANCEL_REQUESTED);
    check(!waiting->transfer.linked && !waiting->transfer.payload, "cancel unlinks and frees receiver storage");
    check(gs_task_next() == root, "cancel resumes receiver once");
    gs_channel_close(domain, rx, 0);
    gs_channel_close(domain, tx, 1);
    check(!gs_tasks.head, "late close does not enqueue a cancelled request twice");
    gs_task_leave();

    check(gs_task_enter(0), "stalled receiver");
    root = gs_task_next();
    domain = gs_task_domain();
    tx = gs_channel_open(1, sizeof received, &rx);
    gs_channel_stage_recv(domain, rx, sizeof received);
    gs_channel_park(root);
    check(gs_task_next() == root && gs_task_failed() && gs_task_error() == GS_TASK_STALLED,
          "no runnable jobs or events left");
    check(!gs_task_lookup(root)->transfer.payload && !gs_task_lookup(root)->transfer.linked,
          "wake for stalled root withdraws its receive");
    gs_channel_close(domain, rx, 0);
    gs_channel_close(domain, tx, 1);
    check(!gs_tasks.head && !gs_channel_endpoint(domain, rx, GS_TASK_RECEIVER),
          "stalled root can close without a late wake");
    gs_task_leave();

    check(gs_task_enter(0), "cancel after a receive committed");
    root = gs_task_next();
    domain = gs_task_domain();
    tx = gs_channel_open(1, sizeof first, &rx);
    check(gs_channel_try_send(domain, tx, &first, sizeof first) == GS_CHANNEL_DELIVERED, "one ready value");
    gs_channel_stage_recv(domain, rx, sizeof received);
    gs_channel_park(root);
    waiting = gs_task_lookup(root);
    check(waiting->state == GS_TASK_READY && waiting->transfer.payload, "received value awaits delivery");
    gs_task_cancel_job(waiting, GS_CANCEL_REQUESTED);
    check(!waiting->transfer.payload && gs_task_next() == root, "cancel retires an already committed receive");
    check(gs_channel_try_recv(domain, rx, &received, sizeof received) == GS_CHANNEL_BLOCKED,
          "committed receive is not rolled back");
    gs_channel_close(domain, rx, 0);
    gs_channel_close(domain, tx, 1);
    gs_task_leave();

    check(gs_task_enter(0), "cancel a non-consuming channel observation");
    gs_task_use_virtual_clock();
    root = gs_task_next();
    domain = gs_task_domain();
    tx = gs_channel_open(1, sizeof received, &rx);
    check(gs_task_select_begin(2), "register timer and channel");
    gs_task_select_add(0, GS_READY_READABLE, domain, rx, 0);
    gs_task_select_add(1, GS_READY_TIMER, domain, 0, 100);
    gs_task_select_wait(root);
    check(gs_tasks.channel_observers == 1 && gs_tasks.first_timer, "both observations armed");
    gs_task_cancel_job(gs_task_lookup(root), GS_CANCEL_REQUESTED);
    check(!gs_tasks.channel_observers && !gs_tasks.first_timer, "cancel retires both observations");
    check(gs_task_next() == root, "one cancellation wake");
    gs_channel_close(domain, rx, 0);
    gs_channel_close(domain, tx, 1);
    gs_task_leave();
}

static void finish_interrupted(uint64_t id, int64_t mode, int64_t sp, const gs_loc *at) {
    (void)id; (void)sp; (void)at;
    check(mode == 2, "interrupted job runs cleanup");
    gs_task_finish(2, 0);
}

static uint64_t test_reader(void) {
#ifdef _WIN32
    FILE *file = fopen("NUL", "rb");
#else
    FILE *file = fopen("/dev/null", "rb");
#endif
    check(file != NULL, "open a real test reader");
    return (uint64_t)(uintptr_t)file;
}

static void check_reader_messages(void) {
    for (int mode = 0; mode < 5; ++mode) {
        check(gs_task_enter(0), "reader channel root");
        uint64_t root = gs_task_next(), domain = gs_task_domain(), rx = 0;
        uint64_t tx = gs_channel_open_readers(1, &rx);
        int before = file_closes;
        gs_channel_stage_reader(domain, tx, test_reader());
        gs_channel_park(root);
        check(gs_task_next() == root && gs_channel_delivered(), "queue owns first reader");
        if (mode == 0 || mode == 1) {
            gs_channel_stage_recv(domain, rx, sizeof(uint64_t));
            gs_channel_park(root);
            if (mode == 0) {
                check(gs_task_next() == root && gs_channel_delivered(), "received reader ready");
                uint64_t token;
                gs_channel_take(&token, sizeof token);
                check(file_closes == before && gs_file_reader_close(token) == 0, "caller closes delivered reader");
            } else {
                gs_task_cancel_job(gs_task_lookup(root), GS_CANCEL_REQUESTED);
                check(gs_task_next() == root && file_closes == before + 1, "cancel after commit closes unclaimed reader");
            }
        } else {
            gs_channel_stage_reader(domain, tx, test_reader());
            gs_channel_park(root);
            check(file_closes == before && !gs_tasks.head, "second reader pending");
            if (mode == 2) {
                gs_channel_close(domain, rx, 0);
                check(gs_task_next() == root && !gs_channel_delivered(), "closed send is refundable");
                uint64_t token;
                gs_channel_take(&token, sizeof token);
                check(file_closes == before + 1 && gs_file_reader_close(token) == 0, "sender gets live uncommitted reader");
            } else if (mode == 3) {
                gs_task_cancel_job(gs_task_lookup(root), GS_CANCEL_REQUESTED);
                check(gs_task_next() == root && file_closes == before + 1, "cancel drops only pending reader");
            } else {
                gs_task_leave();
                check(file_closes == before + 2, "root shutdown releases both queue and pending send");
                continue;
            }
        }
        gs_channel_close(domain, rx, 0);
        gs_channel_close(domain, tx, 1);
        gs_task_leave();
        check(file_closes == before + (mode < 2 ? 1 : 2), "each real reader closed once");
    }
    check(gs_task_enter(0), "reader ring wrap");
    uint64_t root = gs_task_next(), domain = gs_task_domain(), rx = 0;
    uint64_t tx = gs_channel_open_readers(2, &rx);
    uint64_t readers[3] = {test_reader(), test_reader(), test_reader()};
    for (int i = 0; i < 3; ++i) {
        if (i == 2) {
            gs_channel_stage_recv(domain, rx, sizeof(uint64_t));
            gs_channel_park(root);
            check(gs_task_next() == root && gs_channel_delivered(), "oldest reader ready");
            uint64_t token;
            gs_channel_take(&token, sizeof token);
            check(token == readers[0] && !gs_file_reader_close(token), "oldest reader consumed");
        }
        gs_channel_stage_reader(domain, tx, readers[i]);
        gs_channel_park(root);
        check(gs_task_next() == root && gs_channel_delivered(), "wrapped reader enqueued");
    }
    int before = file_closes;
    gs_channel_close(domain, rx, 0);
    check(file_closes == before + 2 && previous_close == readers[1] && last_close == readers[2],
          "last receiver closes wrapped, unclaimed readers in FIFO order");
    gs_channel_close(domain, tx, 1);
    gs_task_leave();
}

static void check_failure_report(void) {
    static const gs_loc origin = { "main.goose", 5 }, a = { "a.goose", 8 }, b = { "b.goose", 13 };
    for (int reverse = 0; reverse < 2; ++reverse) {
        check(gs_task_enter(3), "start reporting root");
        gs_task_report_begin(&origin);
        uint64_t root = gs_task_next(), group = gs_task_group_open();
        uint64_t first = gs_task_spawn(group, &a), second = gs_task_spawn(group, &b);
        uint64_t cancelled = gs_task_spawn(group, &origin);
        gs_task_bind_callback(first, finish_interrupted);
        gs_task_bind_callback(second, finish_interrupted);
        gs_task_bind_callback(cancelled, finish_interrupted);
        /* Two independent completions have arrived before either callback
           propagates its error or cancels the third job. */
        gs_task_set_error(gs_task_lookup(reverse ? second : first), reverse ? 22 : 20);
        gs_task_set_error(gs_task_lookup(reverse ? first : second), reverse ? 20 : 22);
        gs_task_wait(group);
        while (gs_task_next() != root) gs_task_drive_current(0, &origin);
        check(gs_task_failed() && gs_task_error() == 20, "first delivered failure remains primary");
        gs_task_drain_close(group, 0, &origin);
        check(!gs_tasks.jobs && !gs_task_lookup(first) && !gs_task_lookup(second), "failed slots retired");
        for (int i = 0; i < 2; ++i) {
            uint64_t sequence;
            int64_t code;
            check(gs_task_report_next(), "failure survives frame release");
            gs_task_report_codes(&sequence, &code);
            check(sequence == (uint64_t)i + 1 && code == (i ? 22 : 20), "report follows creation order");
            check(gs_tasks.report_cursor->created == (i ? &b : &a), "creation source survives cleanup");
        }
        check(!gs_task_report_next(), "neither sibling cancellation nor parent forwarding adds an error");
        gs_task_leave();
    }
}

static unsigned calls_closed;
static void drop_activation(uint64_t id, int64_t mode, int64_t sp, const gs_loc *at) {
    (void)sp; (void)at;
    check(mode == 2, "activation receives one cleanup");
    uint64_t saved = 0;
    gs_task_call_load(id, &saved, sizeof saved);
    check(saved == id, "the top activation owns these bytes");
    gs_task_call_pop(id, 0);
    ++calls_closed;
}

static void check_activation_slots(void) {
    check(gs_task_enter(0) && gs_task_next(), "root for indirect frames");
    gs_task_set_frame_limit(4096);
    for (unsigned i = 0; i < 4096; ++i) {
        uint64_t id = gs_task_call_reserve(sizeof(uint64_t), 1);
        check(id != 0 && !gs_tasks.jobs, "recursive await retains one task");
        gs_task_call_store(id, &id, sizeof id);
        gs_task_call_bind(id, drop_activation);
    }
    check(!gs_task_call_reserve(1, 1) && gs_task_error() == GS_TASK_CAPACITY, "separate frame limit");
    gs_task_close_calls(0, NULL);
    check(calls_closed == 4096 && !gs_tasks.frames && !gs_task_has_call(), "all activations retired");
    gs_task_leave();
}

int main(void) {
    check_activation_slots();
    check_reader_messages();
    check_failure_report();
    channel_requests();
    selection_lifetime();
    stream_slots();
    uint64_t previous = 0;
    for (int run = 0; run < 2; ++run) {
        check(gs_task_enter(1), "root admitted");
        uint64_t root = gs_task_next(), group = gs_task_group_open();
        check(root && group, "root and group live");
        for (int i = 0; i < 3; ++i) {
            uint64_t id = gs_task_spawn(group, NULL), result = 0;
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
    gs_task_bind_callback(gs_task_spawn(group, NULL), branch);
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
    /* The channel and its sender fit, the second endpoint cannot be
       allocated. Neither half may be published or left in the slot table. */
    check(gs_task_enter(0) && gs_task_next(), "pair admission rollback");
    gs_task_generation = UINT32_MAX - 2;
    uint64_t unpublished = 99;
    check(!gs_channel_open(1, sizeof(int64_t), &unpublished) && !unpublished &&
          gs_task_error() == GS_TASK_CAPACITY, "half-open channel reports capacity");
    for (uint32_t i = 0; i < gs_tasks.used; ++i)
        check(gs_tasks.slots[i].id == gs_tasks.root || gs_tasks.slots[i].kind == GS_TASK_FREE,
              "partial pair retired");
    gs_task_leave();
    puts("task slot generations and wakeups verified");
    return 0;
}

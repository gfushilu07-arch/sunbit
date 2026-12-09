// A cold task is consumed by its root executor or discarded before entry.
namespace task;

enum Wait { Checkpoint, Selection { ticket: u64 }, Channel { ticket: u64 }, Timer { at: i64 }, Ticket { id: u64 }, GroupEnd { id: u64 }, StreamNext { id: u64 }, StreamClose { id: u64 }, StreamItem { id: u64 }, Failure { code: i64 }, IO { ticket: u64 } }
enum Unit { Value }
struct Ready { kind: u8, domain: u64, ticket: u64, at: i64 }
struct Instant { ns: i64 }
struct Group { ticket: u64 }
struct Stream<Y, R> { ticket: u64 }
struct Join<R> { ticket: u64 }
enum Outcome<R> { Completed { value: R }, Failed { code: i64 }, Cancelled { reason: i64 } }
struct SourceSite { file: u8[], line: i64 }
struct Failure { sequence: u64, code: i64, created: SourceSite, suspended: SourceSite, failed: SourceSite }

const REQUESTED: i64 = 1;
const DEADLINE:  i64 = 2;
const CLOSED:    i64 = -1;
const CAPACITY:  i64 = -2;
const STALLED:   i64 = -3;

extern fn enter(max_children: u32) -> bool = "gs_task_enter";
extern fn leave() = "gs_task_leave";
extern fn report_begin() = "gs_task_report_begin";
extern fn source_site() = "gs_task_source_site";
extern fn note_wait() = "gs_task_note_wait";
extern fn observe_error(code: i64) -> i64 = "gs_task_observe_error";
extern fn report_next() -> bool = "gs_task_report_next";
extern fn report_codes(sequence: u64&, code: i64&) = "gs_task_report_codes";
extern fn report_site(kind: u8, file: u8[>..]&) -> i64 = "gs_task_report_site";
extern fn next_ready() -> u64 = "gs_task_next";
extern fn requeue() = "gs_task_requeue";
extern fn new_group() -> u64 = "gs_task_group_open";
extern fn close_scope(id: u64) = "gs_task_end_scope";
extern fn cancel_group(id: u64) -> bool = "gs_task_group_cancel";
extern fn cancel_job(id: u64) -> bool = "gs_task_request_cancel";
extern fn cancellation_pending() -> bool = "gs_task_cancelled";

extern fn clock_now() -> i64 = "gs_task_now";
extern fn after_ms(ms: i64) -> i64 = "gs_task_after_ms";
extern fn virtual_clock() = "gs_task_use_virtual_clock";
extern fn deadline(id: u64, at: i64) = "gs_task_set_deadline";
extern fn sleep_until(at: i64) = "gs_task_sleep_until";
extern fn cancel_reason() -> i64 = "gs_task_cancel_reason";

fn timer(ms: i64) -> Wait { return Wait.Timer { at: after_ms(ms) }; }

extern fn domain() -> u64 = "gs_task_domain";
extern fn select_begin(count: i64) -> bool = "gs_task_select_begin";
extern fn select_add(index: i64, kind: u8, domain: u64, ticket: u64, at: i64) = "gs_task_select_add";
extern fn select_wait(ticket: u64) = "gs_task_select_wait";
extern fn select_result() -> i64 = "gs_task_select_result";

fn ready_time(instant: Instant) -> Ready {
    return Ready { kind: 1, domain: domain(), ticket: 0, at: instant.ns };
}

fn finished<R>(h: const Join<R>&) -> Ready {
    return Ready { kind: 2, domain: domain(), ticket: h.ticket, at: 0 };
}

// The owning task may wait until fewer than limit immediate children are active.
fn below(g: Group, limit: i64) -> Ready {
    return Ready { kind: 4, domain: domain(), ticket: g.ticket, at: limit };
}

fn register_choices<T>(choices: T) -> bool {
    if !select_begin(choices.len) { return false; }
    for i in choices.len {
        let choice = choices[i];
        select_add(i, choice.kind, choice.domain, choice.ticket, choice.at);
    }
    return true;
}

fn register_choices(choice: Ready) -> bool {
    if !select_begin(1) { return false; }
    select_add(0, choice.kind, choice.domain, choice.ticket, choice.at);
    return true;
}

async fn select<T>(choices: T) -> i64 {
    if !register_choices(choices) { fail(CAPACITY); }
    let wait: Wait = Wait.Selection { ticket: current_ticket() };
    await wait;
    return select_result();
}

fn channel_wait() -> Wait { return Wait.Channel { ticket: current_ticket() }; }
fn channel_readable(domain: u64, id: u64) -> Ready {
    return Ready { kind: 3, domain: domain, ticket: id, at: 0 };
}
extern fn channel_park(id: u64) = "gs_channel_park";
extern fn io_park(id: u64) = "gs_io_park";
fn io_wait() -> Wait { return Wait.IO { ticket: current_ticket() }; }

fn checkpoint() -> Wait { return Wait.Checkpoint; }
fn open_group() -> Group {
    let id = new_group();
    if id == 0 { abort("cannot allocate a task group"); }
    return Group { ticket: id };
}
fn open_group(at: Instant) -> Group {
    let group = open_group();
    deadline(group.ticket, at.ns);
    return group;
}
fn close_group(g: Group) { close_scope(g.ticket); }
fn end_group(g: Group) -> Wait { return Wait.GroupEnd { id: g.ticket }; }
fn cancel(g: Group) { cancel_group(g.ticket); }
fn request_cancel<R>(h: const Join<R>&) { cancel_job(h.ticket); }

// The compiler lowers this terminal call in its enclosing async frame.
fn fail(code: i64) { abort("task::fail requires an enclosing async frame"); }

fn completed<R>(step: coro::Step<Wait, R>) -> Outcome<R> {
    match step {
        Done result => { return Outcome<R>.Completed { value: result.value }; },
        Yield => abort("task is still pending"),
    }
}
fn completed(step: coro::Iteration<Wait>) -> Outcome<Unit> {
    match step {
        Done => { return Outcome<Unit>.Completed { value: Unit.Value }; },
        Yield => abort("task is still pending"),
    }
}

fn failed<R>(step: coro::Step<Wait, R>, code: i64) -> Outcome<R> {
    return Outcome<R>.Failed { code: code };
}
fn failed(step: coro::Iteration<Wait>, code: i64) -> Outcome<Unit> {
    return Outcome<Unit>.Failed { code: code };
}
fn cancelled<R>(step: coro::Step<Wait, R>) -> Outcome<R> {
    return Outcome<R>.Cancelled { reason: cancel_reason() };
}
fn cancelled(step: coro::Iteration<Wait>) -> Outcome<Unit> {
    return Outcome<Unit>.Cancelled { reason: cancel_reason() };
}

extern fn new_job(group: u64) -> u64 = "gs_task_spawn";
extern fn is_root() -> bool = "gs_task_is_root";
extern fn install(id: u64) = "gs_task_install";
extern fn tick() = "gs_task_tick";
extern fn io_limit(limit: u32) = "gs_task_set_io_limit";
extern fn frame_limit(limit: u32) = "gs_task_set_frame_limit";
extern fn reserve_call<T, R>() -> u64 = "gs_task_activation_reserve";
extern fn install_call(id: u64) = "gs_task_activation_install";
extern fn save_call<T>(id: u64, value: T) = "gs_task_activation_save";
extern fn load_call<T>(id: u64) -> T = "gs_task_activation_take";
extern fn call_result<R>() -> R = "gs_task_activation_result";
extern fn ignore_call_result() = "gs_task_activation_ignore";
extern fn has_call() -> bool = "gs_task_has_call";
extern fn pop_call(id: u64, completed: bool) = "gs_task_call_pop";
extern fn fail_call(code: i64) = "gs_task_call_fail";
extern fn close_calls() = "gs_task_activation_close";
extern fn pack_cold<T, Storage>(frame: T) -> Storage = "gs_task_pack_cold";
extern fn expand_cold<Storage, T>(args: Storage) -> T = "gs_task_expand_cold";
extern fn save_box<T>(id: u64, value: T) = "gs_task_box_save";
extern fn take_box<T>(id: u64) -> T = "gs_task_box_take";
extern fn park(id: u64) = "gs_task_wait";
extern fn finish_job(status: i64, code: i64) = "gs_task_finish";
extern fn failure_pending() -> bool = "gs_task_failed";
extern fn failure_code() -> i64 = "gs_task_error";
fn interrupted() -> bool { return cancellation_pending() || failure_pending(); }

extern fn new_stream(group: u64) -> u64 = "gs_task_stream";
extern fn current_ticket() -> u64 = "gs_task_current";
extern fn save_item<T>(id: u64, value: T) = "gs_task_item_save";
extern fn take_item<T>(id: u64) -> T = "gs_task_item_take";
extern fn deliver_item(id: u64) = "gs_task_deliver_item";
extern fn wait_stream(id: u64, closing: bool) = "gs_task_stream_wait";
extern fn stream_done(id: u64) -> bool = "gs_task_stream_done";
extern fn release_stream(id: u64) = "gs_task_release_stream";

fn emit_item<Y>(value: Y) -> Wait {
    let id = current_ticket();
    save_item(id, value);
    return Wait.StreamItem { id: id };
}

fn schedule(wait: Wait) {
    note_wait();
    match wait {
        Checkpoint => requeue(),
        Selection registration => select_wait(registration.ticket),
        Channel registration => channel_park(registration.ticket),
        IO registration => io_park(registration.ticket),
        Timer timer => sleep_until(timer.at),
        Ticket ticket => park(ticket.id),
        GroupEnd group => park(group.id),
        StreamNext stream => wait_stream(stream.id, false),
        StreamClose stream => wait_stream(stream.id, true),
        StreamItem stream => deliver_item(stream.id),
        Failure => abort("cannot schedule a failed task"),
    }
}

fn store_result<R>(id: u64, step: coro::Step<Wait, R>) {
    match step {
        Done result => save_box(id, result.value),
        Yield => abort("task has no result"),
    }
}
fn store_result(id: u64, step: coro::Iteration<Wait>) { save_box(id, Unit.Value); }

fn store_call_result<R>(id: u64, event: coro::Step<Wait, R>) {
    match event {
        Done result => save_call(id, result.value),
        Yield => abort("recursive call has no result"),
    }
}
fn store_call_result(id: u64, event: coro::Iteration<Wait>) { save_call(id, Unit.Value); }

fn service_call<T>(id: u64, mode: i64) {
    if mode == 0 { install_call(id); return; }
    var operation = load_call<T>(id);
    if mode == 2 { dispose(take operation); pop_call(id, false); return; }
    let event = poll(operation);
    match event {
        Done => {
            dispose(take operation);
            store_call_result(id, event);
            pop_call(id, true);
            requeue();
        },
        Yield signal => {
            match signal.value {
                Failure err => {
                    dispose(take operation);
                    fail_call(err.code);
                    pop_call(id, false);
                    requeue();
                },
                _ => {
                    save_call(id, take operation);
                    if interrupted() { requeue(); }
                    else { schedule(signal.value); }
                },
            }
        },
    }
}

fn push_call<T, R>(operation: T) -> Wait {
    let id = reserve_call<T, R>();
    if id == 0 { discard(take operation); return checkpoint(); }
    save_call(id, take operation);
    service_call<T>(id, 0);
    return checkpoint();
}

// Mode 0 registers this specialization. Later ticks move its frame out of the
// executor slot, then return exactly one result or one suspended frame to it.
fn service<T>(id: u64, mode: i64) {
    if mode == 0 { install(id); return; }
    var op = take_box<T>(id);
    if mode == 2 {
        dispose(take op);
        finish_job(2, 0);
        return;
    }
    let event = poll(op);
    match event {
        Done => {
            dispose(take op);
            store_result(id, event);
            finish_job(0, 0);
        },
        Yield signal => {
            match signal.value {
                Failure e => { dispose(take op); finish_job(1, e.code); },
                _ => {
                    save_box(id, take op);
                    if interrupted() { requeue(); }
                    else { schedule(signal.value); }
                },
            }
        },
    }
}

fn spawn<T, R>(g: Group, operation: T) -> Join<R> {
    let id = new_job(g.ticket);
    if id == 0 {
        discard(take operation);
        return Join<R> { ticket: 0 };
    }
    save_box(id, take operation);
    service<T>(id, 0);
    return Join<R> { ticket: id };
}

// Keep the child in its scope for failure and cancellation, without retaining
// a completed result until the end of a long-lived group.
extern fn release_on_finish(id: u64) = "gs_task_release_on_finish";
fn launch<T>(g: Group, operation: T) {
    let h = spawn<T, Unit>(g, take operation);
    if h.ticket != 0 { release_on_finish(h.ticket); }
}

fn stream<T, Y, R>(g: Group, operation: T) -> Stream<Y, R> {
    let id = new_stream(g.ticket);
    if id == 0 {
        discard(take operation);
        return Stream<Y, R> { ticket: 0 };
    }
    save_box(id, take operation);
    service<T>(id, 0);
    return Stream<Y, R> { ticket: id };
}

async fn next_stream<Y, R>(id: u64) -> coro::Step<Y, R> {
    let demand: Wait = Wait.StreamNext { id: id };
    await demand;
    if stream_done(id) { return coro::Step<Y, R>.Done { value: take_box<R>(id) }; }
    return coro::Step<Y, R>.Yield { value: take_item<Y>(id) };
}

async fn close_stream(id: u64) {
    let closing: Wait = Wait.StreamClose { id: id };
    await closing;
    release_stream(id);
}

fn wait_for(id: u64) -> Wait { return Wait.Ticket { id: id }; }
async fn join_id<R>(id: u64) -> R {
    await wait_for(id);
    return take_box<R>(id);
}
fn join<R>(h: Join<R>) { return join_id<R>(h.ticket); }

fn run<T>(operation: T, max_children: u32 = 4294967295, max_frames: u32 = 65536, max_io: u32 = 64) {
    return drive(take operation, max_children, false, max_frames, max_io);
}

fn run_virtual<T>(operation: T, max_children: u32 = 4294967295, max_frames: u32 = 65536, max_io: u32 = 64) {
    return drive(take operation, max_children, true, max_frames, max_io);
}

fn start_root(max_children: u32, use_virtual: bool, max_frames: u32, max_io: u32) {
    if !enter(max_children) { abort("cannot start root executor; task::run cannot nest on the same thread"); }
    if use_virtual { virtual_clock(); }
    frame_limit(max_frames);
    io_limit(max_io);
}

fn drive<T>(operation: T, max_children: u32, use_virtual: bool, max_frames: u32, max_io: u32) {
    start_root(max_children, use_virtual, max_frames, max_io);
    defer leave();
    return drive_entered(take operation);
}

fn copy_site(kind: u8) -> SourceSite {
    var file: u8[>..] = [];
    let line = report_site(kind, file);
    return SourceSite { file: file, line: line };
}

fn run_report<T>(operation: T, max_children: u32 = 4294967295, virtual_time: bool = false, max_frames: u32 = 65536, max_io: u32 = 64) {
    start_root(max_children, virtual_time, max_frames, max_io);
    defer leave();
    report_begin();
    let outcome = drive_entered(take operation);
    var failures: Failure[>..] = [];
    while report_next() {
        var sequence: u64 = 0;
        var code:     i64 = 0;
        report_codes(sequence, code);
        failures.push(Failure { sequence: sequence, code: code, created: copy_site(0), suspended: copy_site(1), failed: copy_site(2) });
    }
    return outcome, failures;
}

fn drive_entered<T>(var operation: T) {
    defer dispose(take operation);
    defer close_calls();
    assert(next_ready() != 0 && is_root());
    var event = poll(operation);
    loop {
        match event {
            Done => {
                if failure_pending() { return failed(event, failure_code()); }
                if cancellation_pending() { return cancelled(event); }
                return completed(event);
            },
            Yield signal => {
                match signal.value {
                    Failure error => { return failed(event, error.code); },
                    _ => {
                        if failure_pending() { return failed(event, failure_code()); }
                        if cancellation_pending() { return cancelled(event); }
                        schedule(signal.value);
                    },
                }
            },
        }
        loop {
            assert(next_ready() != 0);
            if is_root() && !has_call() { break; }
            tick();
        }
        if failure_pending() { return failed(event, failure_code()); }
        if cancellation_pending() { return cancelled(event); }
        event = poll(operation);
    }
}

fn discard<T>(operation: T) { dispose(take operation); }

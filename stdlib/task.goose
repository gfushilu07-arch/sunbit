// A cold task is consumed by its root executor or discarded before entry.
namespace task;

enum Wait { Checkpoint, Failure { code: i64 } }
enum Unit { Value }
enum Outcome<R> { Completed { value: R }, Failed { code: i64 }, Cancelled { reason: i64 } }

extern fn enter() -> bool = "gs_task_enter";
extern fn leave() = "gs_task_leave";

fn checkpoint() -> Wait { return Wait.Checkpoint; }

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

fn run<T>(var operation: T) {
    if !enter() { abort("task::run cannot nest on the same thread"); }
    defer leave();
    defer dispose(take operation);
    loop {
        let event = poll(operation);
        match event {
            Done => { return completed(event); },
            Yield signal => {
                match signal.value {
                    Checkpoint => {},
                    Failure error => { return failed(event, error.code); },
                }
            },
        }
    }
}

fn discard<T>(operation: T) { dispose(take operation); }

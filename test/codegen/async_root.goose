import task;

async fn add(n: i64) -> i64 {
    print("start");
    defer print("clean");
    await task::checkpoint();
    print("again");
    await task::checkpoint();
    return n + 2;
}

async fn empty() { await task::checkpoint(); }
fn await(async: i64) -> i64 { return async; }
fn async() -> i64 { return await(40); }

// A more specific application overload must not replace the executor's completion.
fn task::completed(step: coro::Step<task::Wait, i64>) -> i64 { return -1; }

fn main() {
    let unused = add(1);
    defer task::discard(take unused);
    let work = add(async());
    print("cold");
    print(task::run(take work));
    print(task::run(empty()));
}

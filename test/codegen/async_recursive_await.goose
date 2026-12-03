import task;
import time;

async fn chain(n: i64) -> i64 {
    if n == 0 { await task::checkpoint(); return 1; }
    let child = chain(n - 1);
    let value = await take child;
    return value + 1;
}

async fn even(n: i64) -> bool {
    if n == 0 { return true; }
    return await odd(n - 1);
}
async fn odd(n: i64) -> bool {
    if n == 0 { return false; }
    return await even(n - 1);
}

async fn cold_only() {
    let unused = cold_only();
    task::discard(take unused);
}

async fn grouped() -> i64 {
    async scope g {
        let child = g.spawn(chain(3000));
        return await task::join(take child);
    }
}

var cleanups: i64 = 0;
fn dropped() { cleanups += 1; }
async fn pending(n: i64) {
    defer dropped();
    if n == 0 { await time::sleep_ms(10); }
    else { await pending(n - 1); }
}
async fn cancelled() {
    async scope tree until time::after_ms(1) { await pending(12000); }
}

async fn launch(n: i64) -> i64 {
    if n == 0 { return 1; }
    async scope group {
        let operation = relay(n - 1);
        let child = group.spawn(take operation);
        return await task::join(take child);
    }
}
async fn relay(n: i64) -> i64 { return await launch(n); }

fn main() {
    print(task::run(chain(20000), 0));
    print(task::run_virtual(even(20001), 0));
    print(task::run(chain(8), 0, 3));
    print(task::run(cold_only(), 0, 0));
    print(task::run(grouped(), 1));
    print(task::run_virtual(even(2), 0, 1));
    print(task::run_virtual(cancelled(), 0), " released ", cleanups);
    print(task::run(launch(4), 4, 0));
}

import task;

var trace:  i64    = 0;
var shared: i64    = 7;
var items:  i64[3] = [11, 22, 33];
fn mark(n: i64) -> i64 { trace = trace * 10 + n; return n; }
async fn later(n: i64) -> i64 {
    await task::checkpoint();
    shared = 90;
    items[1] = 42;
    return mark(n);
}
fn three(a: i64, b: i64, c: i64) -> i64 { return 100 * a + 10 * b + c; }
struct Pair { a: i64, b: i64 }
async fn expressions() -> i64 {
    let n = three(mark(1), await later(2), mark(3));
    print(n, " ", trace);
    trace = 0;
    shared = 7;
    let v = shared + await later(4) * 2;
    let p = Pair { a: mark(5), b: await later(6) };
    print(v, " ", p, " ", trace);
    trace = 0;
    let a = false && await later(1) > 0;
    let b = true || await later(2) > 0;
    let c = await later(3) > 0 && await later(4) == 4;
    print(a, " ", b, " ", c, " ", trace);
    trace = 0;
    let branch = if await later(1) == 1 { mark(2); await later(3) } else { await later(9) };
    let value = match branch { 3 => await later(4), _ => await later(9) };
    print(branch, " ", value, " ", trace);
    trace = 0;
    items[1] = 22;
    items[mark(1)] += await later(2);
    print(items[1], " ", trace);
    trace = 0;
    let array = [mark(1), await later(2), await later(3)];
    let index = array[await later(1)];
    return 1 + await later(index);
}
async fn stopped() -> i64 {
    defer print("parent done");
    return three(mark(1), await cancelled(), mark(3));
}
async fn cancelled() -> i64 {
    defer print("child done");
    await task::checkpoint();
    return mark(2);
}
async fn cancel_test() {
    async scope g {
        let t = g.spawn(stopped());
        await task::checkpoint();
        task::request_cancel(t);
        await task::join(take t);
    }
}
fn main() {
    print(task::run(expressions()));
    trace = 0;
    print(task::run(cancel_test()));
    print(trace);
}

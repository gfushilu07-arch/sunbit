// The callback reaches the original storage while its driver is running.
coro fn counter(n: i64) yields i64 { yield n; yield replace(); }
var active = counter(1);

fn replace() -> i64 {
    active = counter(5);
    return 2;
}

fn main() {
    print(coro::resume(active));
    print(coro::resume(active));
}

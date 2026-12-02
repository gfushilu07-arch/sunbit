// The first drive suspends. During the second, computing the yielded value
// calls back into the same frame, before its next continuation is published.
coro fn items() yields i64 {
    yield 1;
    yield reenter();
}
var active = items();

fn reenter() -> i64 {
    print("reenter");
    print(coro::resume(active));
    return 2;
}

fn main() {
    print("constructed");
    print(coro::resume(active));
    print(coro::resume(active));
}

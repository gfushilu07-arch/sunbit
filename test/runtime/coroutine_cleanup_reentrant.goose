// Done cannot be published until the last ordinary cleanup finishes.
coro fn items() yields i64 -> i64 {
    yield 1;
    defer replace();
    return 2;
}
var active = items();
fn replace() {
    print("cleaning");
    active = items();
}
fn main() {
    print(coro::resume(active));
    print(coro::resume(active));
}

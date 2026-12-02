// error: a nonlocal return cannot cross a coroutine boundary
fn escape() { return from outer; }
coro fn child() yields i64 {
    defer print("cleanup");
    yield 1;
    escape();
}
fn outer() {
    var c = child();
    defer coro::close(take c);
    print(coro::resume(c));
    print(coro::resume(c));
}
fn main() { outer(); }

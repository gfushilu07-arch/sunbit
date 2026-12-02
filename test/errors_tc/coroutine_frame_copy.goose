// error: a coroutine frame cannot be copied
coro fn values() yields i64 { yield 7; }
fn main() {
    var a = values();
    print(coro::resume(a));
    var b = a;
    print(coro::resume(b));
}

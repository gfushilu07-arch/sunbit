// error: expected a value of type i64, got bool
coro fn items() yields i64 { yield true; }
fn main() {
    var c = items();
    print(coro::resume(c));
}

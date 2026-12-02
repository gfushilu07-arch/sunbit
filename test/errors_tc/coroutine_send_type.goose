// error: cannot pass bool as i64
coro fn echo() yields i64 receives i64 -> i64 { let n = yield 0; return n; }
fn main() {
    var c = echo();
    print(coro::resume(c, true));
}

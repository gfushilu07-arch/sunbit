coro fn echo() yields i64 receives i64 -> i64 { let msg = yield 1; return msg; }
fn main() {
    var a = echo();
    print(coro::start(a));
    print(coro::start(a));
}

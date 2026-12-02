coro fn empty() yields i64 -> i64 { return 17; }
fn abort(msg: const u8[:]) { print("user abort"); }
fn main() {
    var a = empty();
    print(coro::resume(a));
    print(coro::resume(a));
}

// error: cannot suspend while scratch is in scope
coro fn values() yields i64 {
    var scratch: i64[>..] = [];
    scratch.push(8);
    yield scratch[0];
}
fn main() {
    var a = values();
    print(coro::resume(a));
}

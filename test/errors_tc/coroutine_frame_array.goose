// error: a coroutine frame cannot be stored by value in an array
coro fn items() yields i64 { yield 1; }
fn main() {
    var c = items();
    let copies = [c];
}

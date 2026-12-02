// error: resource c leaves its scope without being consumed or closed
coro fn bad() yields i64 {
    defer print("cleanup");
    yield 1;
}
fn main() { var c = bad(); print(coro::resume(c)); }

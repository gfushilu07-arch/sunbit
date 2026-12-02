// error: suspending with a pending defer requires a resource-owning coroutine frame
coro fn bad() yields i64 {
    defer print("cleanup");
    yield 1;
}
fn main() { var c = bad(); print(coro::resume(c)); }

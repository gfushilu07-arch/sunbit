// error: a defer body cannot suspend
coro fn bad() yields i64 {
    defer { yield 1; }
}
fn main() { var c = bad(); print(coro::resume(c)); }

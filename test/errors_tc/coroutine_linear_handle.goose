// error: cannot suspend while h holds a linear value
trusted fn acquire() -> linear u64 { return 9; }
trusted fn release(h: linear u64) {}
coro fn ticks() yields i64 {
    let h = acquire();
    yield 1;
    release(h);
}
fn main() { var f = ticks(); let step = coro::resume(f); }

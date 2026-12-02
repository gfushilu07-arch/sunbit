coro fn labels(text: const u8[:] = "literal") yields i64 {
    let suffix: const u8[:] = "end";
    yield text.len;
    print(text, " ", suffix);
    yield suffix.len;
}
fn main() {
    var c = labels();
    print(coro::resume(c));
    print(coro::resume(c));
    print(coro::resume(c));
}

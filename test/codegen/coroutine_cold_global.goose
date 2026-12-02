// A cold global captures its arguments now and reads other globals when
// driven. Two frames of this specialization keep independent slot contents.
fn capture(n: i64) -> i64 { print("capture ", n); return n; }
export fn add_later(n: i64) -> i64 { return n + later; }
coro fn sample(n: i64) yields i64 -> i64 {
    let saved = add_later(n);
    yield saved;
    return saved + later;
}
var first = sample(capture(1));
var second = sample(capture(2));
var later = 40;

coro fn nested(n: i64) yields i64 {
    if n == 1 { print(coro::resume(inner)); }
    yield n;
}
var outer = nested(1);
var inner = nested(2);

// Standalone checking reaches this declaration before its only constructor.
coro fn unused_items() yields i64 { yield 5; }
fn unused_consumer() {
    var c = unused_items();
    print(coro::resume(c));
}

fn main() {
    print(coro::resume(first));
    later += 1;
    print(coro::resume(second));
    print(coro::resume(first));
    print(coro::resume(second));
    print(coro::resume(outer));
    print(coro::resume(inner));
    // Replace suspended, fresh and completed frames at the same address.
    outer = nested(7);
    outer = nested(8);
    print(coro::resume(outer));
    print(coro::resume(outer));
    outer = nested(9);
    print(coro::resume(outer));
}

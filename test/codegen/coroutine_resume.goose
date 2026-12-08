// Independent frames and lazy construction. Resuming a bidirectional frame
// continues after the yield with the value sent by its caller.
coro fn count_to(n: i64) yields i64 -> i64 {
    print("start ", n);
    var i = 0;
    while i < n {
        yield i;
        i += 1;
    }
    return i;
}

coro fn counter() yields i64 receives i64 -> i64 {
    var total = 0;
    loop {
        let delta = yield total;
        if delta == 0 { return total; }
        total += delta;
    }
}

fn show(step: coro::Step<i64, i64>) {
    match step {
        Yield y => print("yield ", y.value),
        Done d => print("done ", d.value),
    }
}

trusted fn acquire_id() -> linear u64 { return 9; }
trusted fn release_id(h: linear u64) { assert(h == 9); }

coro fn scoped_handle() yields i64 {
    { let h = acquire_id(); release_id(h); }
    yield 1;
}

fn main() {
    var scoped = scoped_handle();
    match coro::resume(scoped) {
        Yield y => assert(y.value == 1),
        Done => assert(false),
    }
    var a = count_to(2);
    var b = count_to(0);
    print("constructed");
    show(coro::resume(a));
    show(coro::resume(b));
    show(coro::resume(a));
    show(coro::resume(a));
    var c = counter();
    show(coro::start(c));
    show(coro::resume(c, 3));
    show(coro::resume(c, 0));
}

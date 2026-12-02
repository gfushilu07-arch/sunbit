// Registration is path-specific. The defer sees the value at the exit.
coro fn exchange(left: bool) yields i64 receives i64 -> i64 {
    var current = 1;
    defer print("outer ", current);
    if left {
        defer print("left ", current);
        current = yield 10;
    } else {
        current = yield 20;
    }
    defer print("late ", current);
    yield current;
    current += 1;
    return current;
}

fn drive(left: bool, sends: i64) {
    var c = exchange(left);
    defer coro::close(take c);
    print(coro::start(c));
    for i in sends { print(coro::resume(c, i + 3)); }
}

coro fn loop_exits() yields i64 {
    for i in 3 {
        defer print("exit ", i);
        yield i;
        if i == 0 { continue; }
        break;
    }
}

fn main() {
    drive(true, 0);
    drive(false, 0);
    drive(true, 1);
    drive(false, 2);
    var c = loop_exits();
    defer coro::close(take c);
    for i in 3 { print(coro::resume(c)); }
}

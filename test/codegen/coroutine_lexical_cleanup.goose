// A cleanup registered after the last suspension runs at its source exit.
coro fn finish(early: bool) yields i64 -> i64 {
    var result = 10;
    yield result;
    defer { print("outer ", result); result += 100; }
    if early { return result; }
    for i in 4 {
        defer print("iteration ", i);
        if i == 0 { continue; }
        if i == 2 { break; }
        result += i;
    }
    defer {
        defer print("within last ", result);
        print("last ", result);
    }
    result
}

coro fn segments() yields i64 {
    for i in 2 {
        {
            defer print("scope ", i);
            if i == 0 { continue; }
        }
        yield i;
    }
}

fn main() {
    var a = finish(true);
    var b = finish(false);
    var c = segments();
    print(coro::resume(a));
    print(coro::resume(b));
    print(coro::resume(a));
    print(coro::resume(b));
    print(coro::resume(c));
    print(coro::resume(c));
}

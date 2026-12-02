enum Command { Add { n: i64 }, Stop }

fn yield(n: i64) -> i64 { n + 1 }
fn initial() -> i64 {
    print("initialized");
    return 4;
}
struct Item { n: i64 = initial() }

coro fn values(arg: Command) yields i64 {
    {
        var scratch: i64[>..] = [];
        scratch.push(3);
        print("scratch ", scratch[0]);
    }
    var item = Item {};
    for i in 1..4 {
        if i == 2 { continue; }
        yield item.n + i;
    }
    match arg {
        Add a => {
            for n, i in [a.n, 8] { yield n + i; }
        },
        Stop => { return; },
    }
}

fn show(s: coro::Iteration<i64>) {
    match s {
        Yield y => print(y.value),
        Done => print("done"),
    }
}

coro fn convert<T>(seed: T) yields T -> T {
    let next = default<T>();
    yield next;
    return seed;
}

fn main() {
    var stream = values(Command.Add { n: 6 });
    print("constructed ", yield(7));
    for i in 5 { show(coro::resume(stream)); }
    var f = convert(3.5);
    match coro::resume(f) { Yield y => print(y.value == 0.0), Done => print(false) }
}

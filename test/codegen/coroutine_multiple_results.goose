import task;

struct End { value: i64 }

fn pair(seed: i64) -> i64, End {
    print("pair ", seed);
    return seed, End { value: seed + 2 };
}

coro fn pieces(seed: i64) yields i64 -> i64 {
    let a, b = pair(seed);
    yield a;
    {
        let a, b = pair(b.value);
        yield b.value;
    }
    return b.value;
}

async fn later(value: i64) -> i64 {
    await task::checkpoint();
    return value;
}

async fn sum(seed: i64) -> i64 {
    let first, other = pair(seed);
    let x, y = await later(first), await later(x + other.value);
    return y;
}

fn main() {
    var iterator = pieces(20);
    print(coro::resume(iterator));
    print(coro::resume(iterator));
    print(coro::resume(iterator));
    print(task::run(sum(20)));
}

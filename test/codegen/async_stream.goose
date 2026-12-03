import task;
import stream;

async fn delayed<T>(n: T) -> T { await task::checkpoint(); return n; }

async coro fn pieces<T>(first: T, second: T) yields T -> i64 {
    defer print("closed");
    print("first");
    yield first;
    let unused = await delayed(7);
    print("second", unused);
    yield await delayed(second);
    return 42;
}

async fn consume(count: i64) -> i64 {
    async scope g {
        let s = g.stream(pieces(20, 22));
        if count == 0 { await stream::close(take s); return 0; }
        for i in count {
            match await stream::next(s) {
                Yield item => {
                    print("item", item.value);
                    if count == 1 {
                        await stream::close(take s);
                        return item.value;
                    }
                },
                Done end => {
                    print("done", end.value);
                    if count == 3 { return end.value; }
                },
            }
        }
    }
    return -1;
}

fn main() {
    for i in [0, 1, 2, 3, 4] { print(task::run(consume(i))); }
}

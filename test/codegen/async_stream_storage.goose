import stream;
import task;

struct Batch { words: i64[600] = [0; 600] }

async coro fn large(n: i64) yields Batch -> i64 {
    var b = Batch { .. };
    b.words[0] = n;
    b.words[599] = n + 1;
    yield b;
    return b.words[599];
}

async fn reuse() -> i64 {
    var sum: i64 = 0;
    async scope g {
        for i in 3 {
            let s = g.stream(large(i));
            match await stream::next(s) {
                Yield b => { sum += b.value.words[0] + b.value.words[599]; },
                Done => { return -1; },
            }
            match await stream::next(s) {
                Yield => { return -2; },
                Done n => { sum += n.value; },
            }
            await stream::close(take s);
        }
    }
    return sum;
}

async coro fn waiting() yields i64 {
    defer print("producer cleanup");
    print("producer started");
    for i in 5 { await task::checkpoint(); }
    print("unexpected item");
    yield 1;
}

async fn child() {
    defer print("consumer cleanup");
    async scope group {
        let s = group.stream(waiting());
        let item = await stream::next(s);
        print(item);
    }
}

async fn cancel_pending() -> i64 {
    async scope g {
        let h = g.spawn(child());
        for i in 3 { await task::checkpoint(); }
        task::request_cancel(h);
        await task::join(take h);
    }
    return -1;
}

async coro fn self_cancel() yields i64 {
    defer print("self cleanup");
    async scope inner {
        inner.cancel();
        yield 81;
    }
}

async fn read_cancelled() {
    async scope g {
        let s = g.stream(self_cancel());
        let item = await stream::next(s);
        print("unexpected delivery ", item);
    }
}

fn main() {
    print(task::run(reuse(), 1));
    print(task::run(cancel_pending()));
    print(task::run(read_cancelled()));
}

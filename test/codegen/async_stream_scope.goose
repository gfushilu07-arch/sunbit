import stream;
import task;

async coro fn words(label: const u8[:]) yields i64 {
    defer print(label, " closed");
    print(label, " entered");
    yield 1;
    print(label, " resumed");
}

async fn siblings() -> i64 {
    async scope group {
        let a = group.stream(words("A"));
        let b = group.stream(words("B"));
        let first = await stream::next(a);
        print(first);
        await stream::close(take a);
        let second = await stream::next(b);
        print(second);
        let finish = await stream::next(b);
        print(finish);
        await stream::close(take b);
    }
    return 2;
}

async fn held() {
    async scope group {
        let s = group.stream(words("held"));
        let first = await stream::next(s);
        let finish = await stream::next(s);
        print(finish);
        group.stream(words("capacity"));
        print("unexpected second stream");
    }
}

fn main() {
    print(task::run(siblings(), 2));
    print(task::run(held(), 1));
}

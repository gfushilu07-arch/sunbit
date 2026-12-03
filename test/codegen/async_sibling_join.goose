import task;

async fn piece(label: const u8[:], n: i64) -> i64 {
    print(label, "1");
    await task::checkpoint();
    print(label, "2");
    return n;
}

async fn total() -> i64 {
    async scope g {
        let a = g.spawn(piece("A", 20));
        let b = g.spawn(piece("B", 22));
        let x = await task::join(take a);
        let y = await task::join(take b);
        return x + y;
    }
}

fn main() { print(task::run(total())); }

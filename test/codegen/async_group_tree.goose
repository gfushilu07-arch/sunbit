import task;

async fn entry(n: i64) -> i64 {
    defer print("closed ", n);
    print("entered ", n);
    await task::checkpoint();
    return n;
}

async fn branch(n: i64) -> i64 {
    defer print("branch close");
    async scope inner {
        let a = inner.spawn(entry(n));
        let b = inner.spawn(entry(n + 1));
        let x = await task::join(take a);
        let y = await task::join(take b);
        return x + y;
    }
}

async fn tree(stop: bool) -> i64 {
    async scope outer {
        let h = outer.spawn(branch(20));
        let peer = outer.spawn(entry(1));
        await task::checkpoint();
        if stop { task::request_cancel(h); }
        let a = await task::join(take h);
        let b = await task::join(take peer);
        return a + b;
    }
}

async fn no_result() { await task::checkpoint(); }
async fn many() -> i64 {
    for round in 3 {
        async scope g {
            for i in 12 { g.spawn(no_result()); }
            let h = g.spawn(no_result());
            let done = await task::join(take h);
            print(done);
        }
    }
    return 39;
}

fn main() {
    print(task::run(tree(false)));
    print(task::run(tree(true)));
    print(task::run(many()));
}

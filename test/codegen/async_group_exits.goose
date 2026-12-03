import task;

async fn child(id: i64, stop: bool) -> i64 {
    defer print("child close ", id);
    print("child start ", id);
    await task::checkpoint();
    if stop { task::fail(17); }
    print("child end ", id);
    return id;
}

async fn example(mode: i64) -> i64 {
    defer print("parent close");
    async scope g {
        defer print("group close");
        let a = g.spawn(child(1, mode == 4));
        let b = g.spawn(child(2, false));
        if mode == 0 { return 9; }
        if mode == 1 { g.cancel(); g.cancel(); }
        if mode == 5 { task::request_cancel(a); }
        await task::checkpoint();
        if mode == 2 { return 8; }
        if mode == 5 { return await task::join(take a); }
    }
    print("group drained");
    return 42;
}

async fn leave_loop(again: bool) {
    for n in 2 {
        async scope g {
            defer print("leave ", n);
            g.cancel();
            if again { continue; }
            break;
        }
    }
    print("past cancellation");
}

async fn submit_during_cleanup() {
    async scope g {
        defer { g.spawn(child(3, false)); print("cleanup finished"); }
    }
    print("past closed group");
}

fn main() {
    for i in 6 { print("mode ", i); print(task::run(example(i))); }
    print(task::run(leave_loop(false)));
    print(task::run(leave_loop(true)));
    print(task::run(submit_during_cleanup()));
}

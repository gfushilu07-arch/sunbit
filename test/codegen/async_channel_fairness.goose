import channel;
import task;
import time;

async fn one(tx: linear channel::Sender<i64>, n: i64) {
    defer channel::close(take tx);
    match await channel::send(tx, n) {
        Sent => {},
        Closed => print("unexpected closed sender"),
    }
}

async fn producers(tx: linear channel::Sender<i64>) {
    defer channel::close(take tx);
    async scope group {
        group.spawn(one(channel::clone(tx), 10));
        group.spawn(one(channel::clone(tx), 20));
        group.spawn(one(channel::clone(tx), 12));
    }
}

async fn drain() -> i64 {
    async scope group {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take rx);
        group.spawn(producers(take tx));
        await time::sleep_ms(3);
        var sum: i64 = 0;
        loop {
            match await channel::recv(rx) {
                Item item => { print("received ", item.value); sum += item.value; },
                Closed => { return sum; },
            }
        }
    }
}

async fn abandoned(rx: linear channel::Receiver<i64>) {
    defer channel::close(take rx);
    defer print("abandoned receiver cleaned");
    match await channel::recv(rx) {
        Item => print("unexpected delivery"),
        Closed => print("unexpected close"),
    }
}

async fn cancel_reader() -> i64 {
    async scope group {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take tx);
        defer channel::close(take rx);
        let h = group.spawn(abandoned(channel::clone(rx)));
        await time::sleep_ms(1);
        task::request_cancel(h);
        let sent = await channel::send(tx, 42);
        match await channel::recv(rx) {
            Item item => { return item.value; },
            Closed => { return -1; },
        }
    }
}

async fn cold() -> i64 {
    let tx, rx = channel::bounded<i64>(1);
    defer channel::close(take rx);
    let operation = one(take tx, 42);
    task::discard(take operation);
    let winner = await task::select(channel::readable(rx), time::ready_at(time::after_ms(3)));
    match await channel::recv(rx) {
        Item => { return -1; },
        Closed => { return winner; },
    }
}

async fn blocked_writer(tx: linear channel::Sender<i64>) {
    defer channel::close(take tx);
    let first = await channel::send(tx, 20);
    let pending = await channel::send(tx, 22);
    print("unexpected cancelled send");
}

async fn cancel_writer() -> i64 {
    async scope group {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take rx);
        let child = group.spawn(blocked_writer(take tx));
        await time::sleep_ms(1);
        task::request_cancel(child);
        var sum: i64 = 0;
        loop {
            match await channel::recv(rx) {
                Item item => { sum += item.value; },
                Closed => { return sum; },
            }
        }
    }
}

async fn delayed(tx: linear channel::Sender<i64>) {
    defer channel::close(take tx);
    await time::sleep_ms(4);
    let sent = await channel::send(tx, 8);
}

async fn observe() -> i64 {
    async scope group {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take rx);
        group.spawn(delayed(take tx));
        let watch = channel::readable(rx);
        let early = await task::select(time::ready_at(time::after_ms(2)), watch);
        let ready = await task::select(time::ready_at(time::after_ms(5)), watch);
        print("selection ", early, " ", ready, " at ", time::now_ns());
        match await channel::recv(rx) {
            Item item => { return item.value; },
            Closed => { return -1; },
        }
    }
}

async fn stale() -> i64 {
    let tx, rx = channel::bounded<i64>(1);
    let observer = channel::readable(rx);
    channel::close(take tx);
    channel::close(take rx);
    return await task::select(observer);
}

fn main() {
    print(task::run_virtual(drain()));
    print(task::run_virtual(cancel_reader()));
    print(task::run_virtual(cold()));
    print(task::run_virtual(cancel_writer()));
    print(task::run_virtual(observe()));
    print(task::run_virtual(stale()));
}

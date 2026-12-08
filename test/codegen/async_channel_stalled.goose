import channel;
import task;
import time;

async fn reader(rx: linear channel::Receiver<i64>) -> i64 {
    defer channel::close(take rx);
    defer print("reader released");
    match await channel::recv(rx) {
        Item item => { return item.value; },
        Closed => { return -1; },
    }
}

async fn waiting_group() -> i64 {
    let tx, rx = channel::bounded<i64>(1);
    defer channel::close(take tx);
    defer print("parent released");
    async scope g {
        let child = g.spawn(reader(take rx));
        return await task::join(take child);
    }
}

async fn unreadable() {
    let tx, rx = channel::bounded<i64>(1);
    defer channel::close(take tx);
    defer channel::close(take rx);
    defer print("observer released");
    let index = await task::select(channel::readable(rx));
    print("unexpected wake ", index);
}

async fn full() {
    let tx, rx = channel::bounded<i64>(1);
    defer channel::close(take tx);
    defer channel::close(take rx);
    defer print("writer released");
    let first = await channel::send(tx, 1);
    let second = await channel::send(tx, 2);
    print("unexpected send ", second);
}

async fn deadline() {
    async scope g until time::after_ms(2) {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take tx);
        defer channel::close(take rx);
        defer print("deadline released at ", time::now_ns());
        let item = await channel::recv(rx);
        print("unexpected wake ", item);
    }
}

fn main() {
    print(task::run(waiting_group()));
    print(task::run_virtual(unreadable()));
    print(task::run_virtual(full()));
    print(task::run_virtual(deadline()));
    print(task::STALLED);
}

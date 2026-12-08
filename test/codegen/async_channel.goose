import task;
import channel;
import time;
async fn produce(tx: linear channel::Sender<i64>) {
    defer channel::close(take tx);
    match await channel::send(tx, 20) { Sent => {}, Closed => { return; } }
    match await channel::send(tx, 22) { Sent => {}, Closed => { return; } }
}

async fn total() -> i64 {
    async scope g {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take rx);
        g.spawn(produce(take tx));
        await time::sleep_ms(5);
        let ready = await task::select(channel::readable(rx), time::ready_at(time::after_ms(3)));
        print("readable ", ready, " at ", time::now_ns());
        var sum: i64 = 0;
        loop {
            match await channel::recv(rx) {
                Item item => { sum += item.value; },
                Closed => { return sum; },
            }
        }
    }
}

async fn discard_receiver(rx: linear channel::Receiver<i64>) {
    defer channel::close(take rx);
    await time::sleep_ms(3);
}

async fn closed() -> i64 {
    async scope g {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take tx);
        g.spawn(discard_receiver(take rx));
        match await channel::send(tx, 20) {
            Sent => print("buffered"),
            Closed => { return -1; },
        }
        match await channel::send(tx, 22) {
            Sent => { return -2; },
            Closed unsent => { print("closed at ", time::now_ns()); return unsent.value; },
        }
    }
}

async fn invalid() {
    let tx, rx = channel::bounded<i64>(0);
    channel::close(take tx);
    channel::close(take rx);
    print("unexpected pair");
}

fn main() {
    print(task::run_virtual(total()));
    print(task::run_virtual(closed()));
    print(task::run_virtual(invalid()));
}

import channel;
import file;
import os;
import task;
import time;

var path: u8[>..] = "gs_channel_reader_";

fn read(reader: linear file::Reader) -> i64 {
    defer file::close(take reader);
    var bytes: u8[>..] = [];
    let n = file::read_into(reader, bytes, 2);
    print("read ", bytes);
    return n;
}

async fn publish(tx: linear channel::Sender<linear file::Reader>, count: i64) {
    defer channel::close(take tx);
    for i in count {
        match file::open_reader(path) {
            Opened reader => {
                match await channel::send<linear file::Reader>(tx, take reader) {
                    Sent => print("sent ", i),
                    Closed returned => { print("refund ", read(take returned)); },
                }
            },
            OpenError e => { task::fail(e); },
        }
    }
}

async fn exchange(mode: i64) -> i64 {
    async scope g {
        {
            let tx, rx = channel::bounded<linear file::Reader>(1);
            defer channel::close(take rx);
            let child = g.spawn(publish(take tx, 2));
            if mode == 0 {
                var n: i64 = 0;
                loop {
                    let item = await channel::recv(rx);
                    match take item {
                        Item reader => { n += read(take reader); },
                        Closed => { return n; },
                    }
                }
            }
            await time::sleep_ms(2);
            if mode == 2 { task::request_cancel(child); }
        }
    }
    return 0;
}

fn main() {
    format_uint(path, random_seed());
    print(write_file(path, "ABCD"));
    for mode in 3 { print(task::run_virtual(exchange(mode))); }
    print(task::run_virtual(cancel_delivery()));
    print(delete_file(path));
}

async fn take_one(rx: linear channel::Receiver<linear file::Reader>) {
    defer channel::close(take rx);
    defer print("receiver released");
    match await channel::recv(rx) {
        Item reader => { print("unexpected read ", read(take reader)); },
        Closed => print("unexpected close"),
    }
}

async fn cancel_delivery() {
    async scope g {
        let tx, rx = channel::bounded<linear file::Reader>(1);
        defer channel::close(take tx);
        let child = g.spawn(take_one(take rx));
        await time::sleep_ms(1);
        match file::open_reader(path) {
            Opened reader => {
                match await channel::send(tx, take reader) {
                    Sent => task::request_cancel(child),
                    Closed returned => { print("unexpected refund ", file::close(take returned)); },
                }
            },
            OpenError e => { task::fail(e); },
        }
    }
}

import channel;
import file;
import net;
import os;
import task;

struct Endpoints { online: bool, source: linear file::Reader, server: linear net::Listener,
                   offset: i64, gain: f32, weight: f64 }
struct Pipe { tx: linear channel::Sender<i64>, rx: linear channel::Receiver<i64> }
fn close_pipe(pipe: Pipe) {
    let tx, rx = take pipe;
    channel::close(take tx);
    channel::close(take rx);
}
fn observe(endpoints: Endpoints) -> bool {
    let online, reader, listener, offset, gain, weight = take endpoints;
    defer net::close(take listener);
    defer file::close(take reader);
    var data: u8[>..] = [];
    assert(offset == -7 && gain == -0.5 && weight == 3.0);
    return online && file::read_into(reader, data, 1) == 1 && net::local_addr(listener).port != 0;
}
fn read_and_close(listener: linear net::Listener) -> bool {
    match file::open_reader("bundle-net-input") {
        OpenError e => { net::close(take listener); return false; },
        Opened r => {
            let level: u8 = 3;
            let endpoints = Endpoints { online: true, source: take r, server: take listener,
                                       offset: -7, gain: -0.5, weight: level };
            return observe(take endpoints);
        },
    }
}
async fn probe() -> bool {
    let tx, rx = channel::bounded<i64>(1);
    close_pipe(Pipe { tx: take tx, rx: take rx });
    match await net::listen(net::loopback(0)) {
        OpenError e => { return false; },
        Opened listener => { return read_and_close(take listener); },
    }
}
fn main() {
    assert(write_file("bundle-net-input", "A"));
    print(task::run(probe()));
    assert(delete_file("bundle-net-input"));
}

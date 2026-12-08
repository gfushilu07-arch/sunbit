import channel;
import task;

struct Block { data: i64[600] }

async fn writer(tx: linear channel::Sender<Block>) {
    defer channel::close(take tx);
    var buffer = default<Block>();
    buffer.data[0] = 20;
    buffer.data[599] = 22;
    let first = await channel::send(tx, buffer);
    buffer.data[0] = 90;
    buffer.data[599] = 9;
    let second = await channel::send(tx, buffer);
}
async fn use_blocks() -> i64 {
    async scope g {
        let tx, rx = channel::bounded<Block>(1);
        defer channel::close(take rx);
        g.spawn(writer(take tx));
        var total: i64 = 0;
        loop {
            match await channel::recv(rx) {
                Item item => {
                    let value = item.value.data[0] + item.value.data[599];
                    print(value);
                    total += value;
                },
                Closed => { return total; },
            }
        }
    }
}
// A concrete application overload remains available to ordinary calls.
// Cold disposal must call the registered close without entering this overload.
fn channel::close(tx: linear channel::Sender<i64>) {
    print("application close");
    channel::close<i64>(take tx);
}
async fn disposable(tx: linear channel::Sender<i64>) {
    defer channel::close<i64>(take tx);
    await task::checkpoint();
}
async fn cold_close() -> i64 {
    let tx, rx = channel::bounded<i64>(1);
    defer channel::close(take rx);
    let op = disposable(take tx);
    task::discard(take op);
    match await channel::recv(rx) {
        Closed => { return 42; },
        Item => { return -1; },
    }
}
fn main() {
    print(task::run_virtual(use_blocks()));
    print(task::run_virtual(cold_close()));
}

import channel;
import task;

type Output = linear channel::Sender<i64>;
struct View { text: const u8[:] }

// error: bind both channel endpoints at the same declaration
async fn missing_receiver() {
    let first = channel::bounded<i64>(1);
    channel::close(take first);
}

// error: channel endpoints are created by channel::bounded or channel::clone
fn forge() { let fake = Output { domain: 1, ticket: 1 }; channel::close(take fake); }

// error: the native channel bridge is private
extern fn bypass(domain: u64, id: u64, sending: bool) = "gs_channel_close";
fn call_bridge() { bypass(0, 0, true); }

// error: a channel message must be a nonempty fixed value without owners, indices or references
async fn borrowed_message() {
    let a, b = channel::bounded<View>(1);
    channel::close(take a);
    channel::close(take b);
}

// error: channel endpoint tx has no registered close at suspension
async fn hold(tx: linear channel::Sender<i64>) {
    await task::checkpoint();
    channel::close(take tx);
}

// error: channel::send and channel::recv must be awaited by the endpoint owner
async fn save_recv(rx: linear channel::Receiver<i64>) {
    defer channel::close(take rx);
    let op = channel::recv(rx);
    task::discard(take op);
}

// error: resource tx was already moved
async fn twice() {
    let tx, rx = channel::bounded<i64>(1);
    channel::close(take tx);
    channel::close(take tx);
    channel::close(take rx);
}

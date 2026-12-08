import task;
import file;
namespace channel;

struct Sender<T> { domain: u64, ticket: u64 }
struct Receiver<T> { domain: u64, ticket: u64 }

extern fn message_width<T>() -> i64 = "gs_channel_message_width";
extern fn native_readers(capacity: i64, rx: u64&) -> u64 = "gs_channel_open_readers";
extern fn native_open(capacity: i64, width: i64, rx: u64&) -> u64 = "gs_channel_open";
extern fn native_clone(domain: u64, id: u64, sending: bool) -> u64 = "gs_channel_clone";
extern fn native_close(domain: u64, id: u64, sending: bool) = "gs_channel_close";

fn bounded<T>(capacity: i64) -> linear Sender<T>, linear Receiver<T> {
    var rx: u64 = 0;
    var tx: u64 = 0;
    const if same<T, linear file::Reader> { tx = native_readers(capacity, rx); }
    else { tx = native_open(capacity, message_width<T>(), rx); }
    let domain = task::domain();
    return Sender<T> { domain: domain, ticket: tx }, Receiver<T> { domain: domain, ticket: rx };
}

fn clone<T>(tx: const Sender<T>&) -> linear Sender<T> {
    return Sender<T> { domain: tx.domain, ticket: native_clone(tx.domain, tx.ticket, true) };
}
fn clone<T>(rx: const Receiver<T>&) -> linear Receiver<T> {
    return Receiver<T> { domain: rx.domain, ticket: native_clone(rx.domain, rx.ticket, false) };
}

fn close<T>(tx: linear Sender<T>) { native_close(tx.domain, tx.ticket, true); }
fn close<T>(rx: linear Receiver<T>) { native_close(rx.domain, rx.ticket, false); }

enum SendResult<T> { Sent, Closed { value: T } }
enum ReceiveResult<T> { Item { value: T }, Closed }

extern fn put_value<T>(domain: u64, id: u64, value: T) = "gs_channel_put_value";
extern fn stage_recv(domain: u64, id: u64, width: i64) = "gs_channel_stage_recv";
extern fn delivered() -> bool = "gs_channel_delivered";
extern fn get_value<T>() -> T = "gs_channel_get_value";

async fn sending<T>(domain: u64, id: u64, value: T) -> SendResult<T> {
    put_value(domain, id, value);
    await task::channel_wait();
    if delivered() { return SendResult<T>.Sent; }
    return SendResult<T>.Closed { value: value };
}

async fn receiving<T>(domain: u64, id: u64) -> ReceiveResult<T> {
    stage_recv(domain, id, message_width<T>());
    await task::channel_wait();
    if delivered() { return ReceiveResult<T>.Item { value: get_value<T>() }; }
    return ReceiveResult<T>.Closed;
}

async fn sending_reader(domain: u64, id: u64, reader: linear file::Reader) -> bool {
    put_value(domain, id, take reader);
    await task::channel_wait();
    return delivered();
}
async fn receiving_reader(domain: u64, id: u64) -> bool {
    stage_recv(domain, id, message_width<linear file::Reader>());
    await task::channel_wait();
    return delivered();
}
fn send<T>(tx: const Sender<T>&, value: T) {
    const if same<T, linear file::Reader> { return sending_reader(tx.domain, tx.ticket, take value); }
    else { return sending(tx.domain, tx.ticket, value); }
}
fn recv<T>(rx: const Receiver<T>&) {
    const if same<T, linear file::Reader> { return receiving_reader(rx.domain, rx.ticket); }
    else { return receiving<T>(rx.domain, rx.ticket); }
}

// A committed or refunded reader stays in the executor until the caller
// has crossed its cancellation checkpoint and can consume the result.
fn finish_reader_send(sent: bool) -> SendResult<linear file::Reader> {
    if sent { return SendResult<linear file::Reader>.Sent; }
    return SendResult<linear file::Reader>.Closed { value: get_value<linear file::Reader>() };
}
fn finish_reader_recv(received: bool) -> ReceiveResult<linear file::Reader> {
    if received { return ReceiveResult<linear file::Reader>.Item { value: get_value<linear file::Reader>() }; }
    return ReceiveResult<linear file::Reader>.Closed;
}
fn readable<T>(rx: const Receiver<T>&) -> task::Ready { return task::channel_readable(rx.domain, rx.ticket); }

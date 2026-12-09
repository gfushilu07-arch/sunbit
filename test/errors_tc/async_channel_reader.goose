import channel;
import file;
import task;

type Inbox = linear channel::Receiver<linear file::Reader>;
type Result = channel::ReceiveResult<linear file::Reader>;

// error: match take the owning channel result to consume it
fn copy(result: Result) { match result { Item reader => file::close(take reader), Closed => 0 } }

// error: bind the reader carried by this channel result
fn skip(result: Result) { match take result { Item => {}, Closed => {} } }

// error: match each owning channel result variant by value
fn wildcard(result: Result) { match take result { _ => {} } }

// error: consume owning channel result result before suspension
async fn postpone(rx: Inbox) {
    defer channel::close(take rx);
    let result = await channel::recv(rx);
    await task::checkpoint();
    match take result { Item reader => file::close(take reader), Closed => 0 }
}

// error: the channel driver is private
fn forge() { let result = channel::finish_reader_recv(true); match take result { Item reader => file::close(take reader), Closed => 0 } }

// error: an owned result must be consumed
async fn discard(rx: Inbox) { defer channel::close(take rx); await channel::recv(rx); }

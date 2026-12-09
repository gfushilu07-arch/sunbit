import channel;
import file;
import io;
import task;

// error: io::create_new must be awaited to receive its owned result
fn detached_create() { task::discard(io::create_new("out")); }

async fn detached_write(writer: linear file::Writer) {
    defer file::close(take writer);
    // error: io::write_at must be awaited by the writer owner
    let saved = io::write_at(writer, 0, "x");
    task::discard(take saved);
}

async fn unprotected(writer: linear file::Writer) {
    // error: writer writer has no registered close at suspension
    print(await io::write_at(writer, 0, "x"));
    file::close(take writer);
}

fn reused(writer: linear file::Writer) {
    file::close(take writer);
    // error: was already moved
    file::close(take writer);
}

// error: the asynchronous I/O driver is private
fn forged() { match file::finish_create(0) { Created w => { file::close(take w); }, CreateError code => {} } }

fn token(writer: linear file::Writer) {
    // error: the representation of an owned file writer is private
    print(writer.token);
    file::close(take writer);
}

fn send_writer() {
    // error: a channel message must be a nonempty fixed value
    let tx, rx = channel::bounded<linear file::Writer>(1);
    channel::close(take tx);
    channel::close(take rx);
}

fn consume(writer: linear file::Writer) -> i64 { return file::close(take writer); }

fn deferred_wrapper(writer: linear file::Writer) {
    var status: i64 = 0;
    // error: deferred ownership transfer requires the standard resource close operation
    defer status = consume(take writer);
}

fn deferred_index(writer: linear file::Writer, index: i64) {
    var codes: i64[2] = [0, 0];
    // error: a deferred resource move must directly close the resource
    defer codes[index] = file::close(take writer);
}

fn duplicate_close(writer: linear file::Writer) {
    var status: i64 = 0;
    defer status = file::close(take writer);
    // error: writer is reserved for closing
    file::close(take writer);
}

async fn overlap(writer: linear file::Writer) {
    // error: cannot move a writer while the same call borrows it
    let result = await io::write_at(writer, consume(take writer), "x");
    print(result);
}

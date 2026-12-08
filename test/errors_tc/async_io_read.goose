import file;
import io;
import task;

async fn detached(reader: linear file::Reader) {
    defer file::close(take reader);
    // error: io::read_at must be awaited by the reader owner
    let saved = io::read_at(reader, 0);
    task::discard(take saved);
}

fn stolen(reader: linear file::Reader) -> i64 { return file::close(take reader); }

async fn overlap(reader: linear file::Reader) {
    // error: cannot move a reader while the same call borrows it
    let value = await io::read_at(reader, stolen(take reader));
    print(value);
}

// error: the asynchronous I/O driver is private
extern fn backend() -> u64 = "gs_uv_backend_token";
fn forge() { print(backend()); }

// error: the asynchronous I/O driver is private
fn private_call() { print(io::backend()); }

// error: io::open_reader must be awaited to receive its owned result
fn native_status() { print(task::run(io::open_reader("input"))); }

// error: the asynchronous I/O driver is private
fn adopt() { match file::finish_open(0) { Opened r => { file::close(take r); }, OpenError => {} } }

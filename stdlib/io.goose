// Positioned reads on an owned file. Only the direct await borrows the reader.
namespace io;
import file;
import task;

enum ReadResult { Data { len: i64, bytes: u8[4096] }, Eof, ReadError { code: i64 } }

extern fn backend() -> u64 = "gs_uv_backend_token";
extern fn submit(driver: u64, token: u64, offset: i64, max: i64) = "gs_io_read_begin";
extern fn collect(bytes: u8[4096]&) -> i64 = "gs_io_read_take";

async fn reading(token: u64, offset: i64, max: i64) -> ReadResult {
    submit(backend(), token, offset, max);
    await task::io_wait();
    var bytes: u8[4096] = [0; 4096];
    let n = collect(bytes);
    if n < 0 { return ReadResult.ReadError { code: n }; }
    if n == 0 { return ReadResult.Eof; }
    return ReadResult.Data { len: n, bytes: bytes };
}
fn read_at(reader: const own file::Reader&, offset: i64, max: i64 = 4096) {
    return reading(reader.token, offset, max);
}

// A cold open snapshots the path before the calling expression ends.
struct Path { size: i64, bytes: u8[4096] = [0; 4096] }
extern fn submit_open(driver: u64, bytes: const u8[:], size: i64) = "gs_io_open_begin";
extern fn open_error() -> i64 = "gs_io_open_error";

async fn opening(path: Path) -> i64 {
    submit_open(backend(), path.bytes, path.size);
    await task::io_wait();
    return open_error();
}

fn open_reader(path: const u8[:]) {
    var saved = Path { size: path.len };
    if path.len < 4096 { for i in path.len { saved.bytes[i] = path[i]; } }
    return opening(saved);
}

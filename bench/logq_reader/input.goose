import os;

// The comparison driver substitutes this module for logq's range reader.
extern fn reader_open(path: const u8[:]) -> bool = "bench_reader_open";
extern fn reader_chunk(max: i64, out: u8[>..]&) -> i64 = "bench_reader_chunk";
extern fn reader_close() = "bench_reader_close";

fn each_file_chunk<F>(path: const u8[:]) -> bool {
    if !reader_open(path) { write_stderr(str(path, ": cannot read file\n")); return false; }
    defer reader_close();
    loop {
        var chunk: u8[>..] = [];
        let size = reader_chunk(65536, chunk);
        if size < 0 { write_stderr(str(path, ": cannot read file\n")); return false; }
        if size == 0 { return true; }
        if !F(chunk) { return false; }
    }
}

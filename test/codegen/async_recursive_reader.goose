import file;
import os;
import task;
import time;

var path: u8[>..] = "gs_recursive_reader_";

async fn descend(reader: linear file::Reader, n: i64, mode: i64) -> i64 {
    defer file::close(take reader);
    defer print("closed ", n);
    if n == 0 {
        if mode == 2 { await time::sleep_ms(10); }
        if mode == 3 { task::fail(41); }
        return 1;
    }
    match file::open_reader(path) {
        Opened next => {
            let operation = descend(take next, n - 1, mode);
            let result = await take operation;
            return result + 1;
        },
        OpenError e => { task::fail(e); },
    }
    return -1;
}

async fn root(mode: i64) -> i64 {
    async scope g until time::after_ms(2) {
        match file::open_reader(path) {
            Opened first => { return await descend(take first, 3, mode); },
            OpenError e => { task::fail(e); },
        }
    }
    return -1;
}

fn main() {
    format_uint(path, random_seed());
    print(write_file(path, "A"));
    for mode in 4 {
        let limit: u32 = if mode == 1 { 1 } else { 8 };
        let result, errors = task::run_report(root(mode), 0, true, limit);
        print(result, " errors ", errors.len);
        for e in errors { print("origin ", e.sequence, " ", e.code, " ", e.failed.line); }
    }
    print(delete_file(path));
}

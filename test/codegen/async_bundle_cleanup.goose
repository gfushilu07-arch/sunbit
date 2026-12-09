// Modes 0..3 select a missing second file, early return, full read, and deadline.
// Register the right close first so the observed order differs from plain reverse acquisition.
import file;
import os;
import task;
import time;

struct Readers { first: linear file::Reader, second: linear file::Reader, tag: i64 }

var first_path: u8[>..] = [];
var second_path: u8[>..] = [];
var missing_path: u8[>..] = [];
var left_status: i64 = -1;
var right_status: i64 = -1;

fn open_second(mode: i64) -> file::OpenResult {
    if mode == 0 { return file::open_reader(missing_path); }
    return file::open_reader(second_path);
}

fn sync_use(mode: i64) -> i64 {
    match file::open_reader(first_path) {
        OpenError e => { return -1; },
        Opened first => {
            match open_second(mode) {
                OpenError e => { left_status = file::close(take first); return -2; },
                Opened second => {
                    let pair = Readers { first: take first, second: take second, tag: mode };
                    let l, r, tag = take pair;
                    defer print("right ", right_status);
                    defer right_status = file::close(take r);
                    defer print("left ", left_status);
                    defer left_status = file::close(take l);
                    if tag == 1 { return 7; }
                    var size: i64 = 0;
                    {
                        var bytes: u8[>..] = [];
                        assert(file::read_into(l, bytes, 1) == 1);
                        assert(file::read_into(r, bytes, 1) == 1);
                        print(bytes);
                        size = bytes.len;
                    }
                    return size + tag;
                },
            }
        },
    }
}

fn forward(pair: Readers) -> Readers { return take pair; }

async fn async_use(mode: i64) -> i64 {
    match file::open_reader(first_path) {
        OpenError e => { return -1; },
        Opened first => {
            match open_second(mode) {
                OpenError e => { left_status = file::close(take first); return -2; },
                Opened second => {
                    let pair = Readers { first: take first, second: take second, tag: mode };
                    let moved = forward(take pair);
                    let l, r, tag = take moved;
                    defer print("right ", right_status);
                    defer right_status = file::close(take r);
                    defer print("left ", left_status);
                    defer left_status = file::close(take l);
                    print("waiting");
                    await time::sleep_ms(if tag == 3 { 20 } else { 1 });
                    print("resumed");
                    if tag == 1 { return 7; }
                    var size: i64 = 0;
                    {
                        var bytes: u8[>..] = [];
                        assert(file::read_into(l, bytes, 1) == 1);
                        assert(file::read_into(r, bytes, 1) == 1);
                        print(bytes);
                        size = bytes.len;
                    }
                    return size + tag;
                },
            }
        },
    }
}

async fn timed(mode: i64) -> i64 {
    async scope g until time::after_ms(5) {
        return await async_use(mode);
    }
    return -3;
}

fn main() {
    first_path.append("gs_async_bundle_");
    format_uint(first_path, random_seed());
    second_path.append(first_path);
    second_path.append("_second");
    missing_path.append(first_path);
    missing_path.append("/missing");
    assert(write_file(first_path, "A"));
    assert(write_file(second_path, "B"));
    for mode in 3 {
        left_status = -1; right_status = -1;
        print("sync ", sync_use(mode));
        print("closed ", left_status, " ", right_status);
    }
    for mode in 4 {
        left_status = -1; right_status = -1;
        print(task::run_virtual(timed(mode)));
        print("closed ", left_status, " ", right_status);
    }
    assert(delete_file(first_path));
    assert(delete_file(second_path));
}

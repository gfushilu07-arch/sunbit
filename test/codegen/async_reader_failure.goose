import os;
import file;
import task;

async fn read(r: linear file::Reader, stop: bool) -> i64 {
    defer file::close(take r);
    defer print("leaf cleanup");
    await task::checkpoint();
    {
        var bytes: u8[>..] = [];
        print(file::read_into(r, bytes, 2), " ", bytes);
    }
    if stop { task::fail(17); }
    print("leaf returned");
    return 40;
}

async fn parent(first: linear file::Reader, second: linear file::Reader, stop: bool) -> i64 {
    defer file::close(take first);
    defer print("parent cleanup");
    let n = await read(take second, stop);
    print("parent resumed");
    return n + 2;
}

fn launch(path: const u8[:], mode: i64) {
    match file::open_reader(path) {
        Opened a => {
            match file::open_reader(path) {
                Opened b => {
                    let op = parent(take a, take b, mode == 1);
                    if mode == 0 { task::discard(take op); }
                    else { print(task::run(take op)); }
                },
                OpenError e => { print(e); file::close(take a); },
            }
        },
        OpenError e => print(e),
    }
}

fn main() {
    var path: u8[>..] = "gs_async_reader_";
    format_uint(path, random_seed());
    print(write_file(path, "abcd"));
    for i in 3 { launch(path, i); }
    print(delete_file(path));
}

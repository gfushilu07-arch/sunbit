import file;
import os;
import stream;
import task;

async coro fn bytes(r: linear file::Reader) yields i64 -> i64 {
    defer file::close(take r);
    defer print("producer closed");
    print("opened");
    {
        var b: u8[>..] = [];
        print(file::read_into(r, b, 1));
    }
    yield 65;
    await task::checkpoint();
    task::fail(73);
}

async fn consume(r: linear file::Reader, mode: i64) -> i64 {
    async scope g {
        let s = g.stream(bytes(take r));
        if mode == 1 { await stream::close(take s); return 1; }
        if mode >= 2 {
            let item = await stream::next(s);
            print(item);
            if mode == 2 { return 2; }
            if mode == 3 { print("waiting again"); let end = await stream::next(s); print(end); }
            if mode == 5 { g.cancel(); }
        }
    }
    return 0;
}

fn main() {
    var path: u8[>..] = "gs_async_stream_reader_";
    format_uint(path, random_seed());
    print(write_file(path, "A"));
    for mode in 6 {
        match file::open_reader(path) {
            Opened r => {
                let op = consume(take r, mode);
                if mode == 4 { print(task::run(take op, 0)); }
                else { print(task::run(take op)); }
            },
            OpenError e => print(e),
        }
    }
    print(delete_file(path));
}

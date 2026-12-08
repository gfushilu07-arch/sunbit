import file;
import os;
import task;

async fn inspect(r: linear file::Reader) -> i64 {
    defer file::close(take r);
    defer print("child cleanup");
    print("child entered");
    await task::checkpoint();
    var n: i64 = 0;
    {
        var bytes: u8[>..] = [];
        n = file::read_into(r, bytes, 2);
    }
    return n;
}

async fn parent(first: linear file::Reader, second: linear file::Reader, mode: i64) -> i64 {
    defer file::close(take first);
    defer print("parent cleanup");
    if mode >= 5 {
        file::close(take second);
        for i in 1 {
            async scope inner {
                inner.cancel();
                if mode == 6 { continue; }
                break;
            }
        }
        print("past cancellation");
        return -1;
    }
    async scope g {
        // This loop exit stays inside g. The second input can still move below.
        loop { break; }
        if mode == 3 {
            g.cancel();
            return await inspect(take second);
        }
        let h = g.spawn(inspect(take second));
        if mode == 4 { print("unexpected admission"); }
        if mode == 0 { return 9; }
        await task::checkpoint();
        if mode == 1 { g.cancel(); }
        return await task::join(take h);
    }
}

fn launch(path: const u8[:], mode: i64) {
    match file::open_reader(path) {
        Opened a => {
            match file::open_reader(path) {
                Opened b => {
                    let op = parent(take a, take b, mode);
                    if mode == 4 { print(task::run(take op, 0)); }
                    else { print(task::run(take op)); }
                },
                OpenError e => { file::close(take a); print(e); },
            }
        },
        OpenError e => print(e),
    }
}

fn main() {
    var path: u8[>..] = "gs_task_group_reader_";
    format_uint(path, random_seed());
    print(write_file(path, "abcd"));
    for mode in 7 { launch(path, mode); }
    print(delete_file(path));
}

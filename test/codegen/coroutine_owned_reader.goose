import os;
import file;

coro fn lines(input: linear file::Reader, id: i64) yields i64 -> i64 {
    defer file::close(take input);
    defer print("outer ", id);
    yield 1;
    for i in 2 {
        defer print("step ", i);
        {
            var data: u8[>..] = [];
            print(file::read_into(input, data, 2), " ", data);
        }
        yield i + 2;
    }
    return 8;
}

fn pass_frame<T>(frame: T) -> T { return take frame; }

fn stop_scanning() { return from drive; }

fn drive(path: const u8[:], turns: i64) {
    match file::open_reader(path) {
        Opened r => {
            var initial = lines(take r, turns);
            var c = pass_frame(take initial);
            defer coro::close(take c);
            for i in turns { print(coro::resume(c)); }
            if turns == 2 { stop_scanning(); }
            // In the host trace this open brackets the driver's close. At
            // the first yield input is live; when Done arrives it is closed.
            if turns == 1 || turns == 4 {
                match file::open_reader(path) {
                    Opened probe => file::close(take probe),
                    OpenError code => print(code),
                }
            }
        },
        OpenError code => print("error ", code),
    }
}

coro fn acquire(id: u64) yields i64 {
    var opened = file::open_reader(path_for(id));
    match take opened {
        Opened r => {
            defer file::close(take r);
            yield 7;
            { var data: u8[>..] = []; print(file::read_into(r, data), " ", data); }
            yield 8;
        },
        OpenError code => print(code),
    }
}

struct ReaderPair { left: linear file::Reader, right: linear file::Reader }

coro fn pair(a: linear file::Reader, b: linear file::Reader) yields i64 {
    let readers = ReaderPair { left: take a, right: take b };
    let left, right = take readers;
    defer file::close(take right);
    defer file::close(take left);
    yield 9;
}

fn argument(r: linear file::Reader, sequence: i64) -> linear file::Reader {
    print("arg ", sequence);
    return take r;
}

fn drive_pair(path: const u8[:], start: bool) {
    match file::open_reader(path) {
        Opened a => {
            match file::open_reader(path) {
                Opened b => {
                    var c = pair(argument(take a, 1), argument(take b, 2));
                    if start { print(coro::resume(c)); }
                    coro::close(take c);
                },
                OpenError code => { print(code); file::close(take a); },
            }
        },
        OpenError code => print(code),
    }
}

fn path_for(id: u64) -> u8[>..] {
    var path: u8[>..] = "gs_frame_reader_";
    format_uint(path, id);
    return path;
}

fn main() {
    let id = random_seed();
    let path = path_for(id);
    print(write_file(path, "abcd"));
    for i in 5 { drive(path, i); }
    drive_pair(path, false);
    drive_pair(path, true);
    for n in 3 {
        var c = acquire(id);
        for i in n { print(coro::resume(c)); }
        coro::close(take c);
    }
    print(delete_file(path));
}

// runtime-debug: consume a real file, reborrow it, then leave by several exits.
import file;
import os;

type Input = linear file::Reader;

fn take<T>(x: T) -> T { return x; }
fn own() -> i64 { return take(1) + take<i64>(1); }

fn transfer(r: Input) -> linear Input { return take r; }
fn once<F>() { F(); }

fn escape() { return 23 from scan; }

fn scan(path: const u8[:], early: bool) -> i64 {
    let opened = file::open_reader(path);
    match take opened {
        Opened source => {
            let r = transfer(take source);
            defer file::close(take r);
            var bytes: u8[>..] = [];
            let first = file::read_into(r, bytes, own());
            if early { escape(); }
            let rest = file::read_into(r, bytes, 4);
            print(first, " ", rest, " ", bytes);
            return file::read_into(r, bytes, 2);
        },
        OpenError code => { if code > 0 { return -1; } return -2; },
    }
}

fn main() {
    const assert holds_linear<Input>, "file resources carry one close obligation";
    var path: u8[>..] = "gs_owned_reader_fixture_";
    format_uint(path, random_seed());
    print(write_file(path, "ABCDE"));
    print(scan(path, false));
    print(scan(path, true));
    once() {
        for i in 3 {
            match file::open_reader(path) {
                Opened r => {
                    if i == 0 { defer file::close(take r); continue; }
                    var status: i64 = -1;
                    { defer status = file::close(take r); }
                    print(status);
                    break;
                },
                OpenError code => { print(code); break; },
            }
        }
    }
    print(delete_file(path));
    print(scan(path, false));
}

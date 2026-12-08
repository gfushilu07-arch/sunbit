// Transfer two actual readers together, then borrow and close them independently.
import file;
import os;

struct Readers { first: linear file::Reader, second: linear file::Reader }

fn forward(pair: Readers) -> Readers { return take pair; }
fn consume(pair: Readers, early: bool) -> i64 {
    let left, right = take pair;
    defer file::close(take left);
    defer file::close(take right);
    if early { return 7; }
    var bytes: u8[>..] = [];
    let a = file::read_into(left, bytes, 1);
    let b = file::read_into(right, bytes, 1);
    return a + b;
}

fn try_pair(second: const u8[:], early: bool) -> i64 {
    match file::open_reader("bundle-input") {
        OpenError e => { return -1; },
        Opened first => {
            match file::open_reader(second) {
                OpenError e => { file::close(take first); return -2; },
                Opened other => {
                    let handles = Readers { first: take first, second: take other };
                    let moved = forward(take handles);
                    return consume(take moved, early);
                },
            }
        },
    }
}
fn main() {
    assert(write_file("bundle-input", "A"));
    assert(write_file("bundle-second", "B"));
    print(try_pair("bundle-input/missing", false));
    print(try_pair("bundle-second", true));
    print(try_pair("bundle-second", false));
    assert(delete_file("bundle-input"));
    assert(delete_file("bundle-second"));
}

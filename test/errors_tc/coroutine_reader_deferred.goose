// error: frame is reserved for closing
import file;

coro fn read_one() yields i64 {
    match file::open_reader("input") {
        Opened input => {
            defer file::close(take input);
            yield 1;
        },
        OpenError code => { print(code); },
    }
}

fn main() {
    var frame = read_one();
    defer coro::close(take frame);
    print(coro::resume(frame));
    coro::close(take frame);
}

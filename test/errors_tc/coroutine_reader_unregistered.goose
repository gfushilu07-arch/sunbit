// error: reader input has no registered close at yield
import file;

coro fn read_one() yields i64 {
    match file::open_reader("input") {
        Opened input => {
            yield 1;
            file::close(take input);
        },
        OpenError code => { print(code); },
    }
}

fn main() { var frame = read_one(); print(coro::resume(frame)); }

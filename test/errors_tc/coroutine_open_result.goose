// error: consume file open result opened before yield
import file;

coro fn read_one() yields i64 {
    let opened = file::open_reader("input");
    yield 1;
    match take opened {
        Opened r => file::close(take r),
        OpenError code => print(code),
    }
}

fn main() { var frame = read_one(); print(coro::resume(frame)); }

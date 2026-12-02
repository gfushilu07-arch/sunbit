// error: suspending with a pending file close requires a resource-owning coroutine frame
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

fn main() { var frame = read_one(); print(coro::resume(frame)); }

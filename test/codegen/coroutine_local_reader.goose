import os;
import file;

fn fixture_path(id: u64) -> u8[>..] {
    var path: u8[>..] = "gs_owned_coroutine_fixture_";
    format_uint(path, id);
    return path;
}

coro fn pieces(id: u64) yields i64 {
    yield 1;
    {
        match file::open_reader(fixture_path(id)) {
            Opened r => {
                defer file::close(take r);
                var data: u8[>..] = [];
                print(file::read_into(r, data), " ", data);
            },
            OpenError code => { print("unexpected open error ", code); },
        }
    }
    yield 2;
}
fn main() {
    let id = random_seed();
    let path = fixture_path(id);
    var c = pieces(id);
    print(coro::resume(c));
    print(write_file(path, "local"));
    print(coro::resume(c));
    print(delete_file(path));
    print(coro::resume(c));
}

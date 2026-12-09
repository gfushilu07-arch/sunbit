namespace counter;
import file;

struct Count { bytes: i64 }

fn finish(reader: linear file::Reader) -> i64 {
    var total: i64 = 0;
    var chunk: u8[>..] = [];
    loop {
        chunk.resize(0, 0);
        let n = file::read_into(reader, chunk, 4096);
        if n < 0 { total = -1; break; }
        if n == 0 { break; }
        total += n;
    }
    if file::close(take reader) != 0 { return -1; }
    return total;
}

thread_fn worker(path: u8[]) {
    match file::open_reader(path) {
        Opened reader => {
            let n = finish(take reader);
            qput(Count { bytes: n });
        },
        OpenError code => { qput(Count { bytes: -1 }); },
    }
}

fn path_bytes(path: const u8[:]) -> u8[>..] {
    var owned: u8[>..] = [];
    owned.append(path);
    return owned;
}

fn bytes(path: const u8[:]) -> i64 {
    let worker_id = thread_spawn(worker, path_bytes(path));
    thread_wait(worker_id);
    return qget<Count>().bytes;
}

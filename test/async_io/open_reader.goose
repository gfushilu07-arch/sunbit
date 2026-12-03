import file;
import io;
import os;
import task;
import time;

var path: u8[>..] = "gs_open_";

async fn bytes() -> i64 {
    let opened = await io::open_reader(path);
    match take opened {
        Opened reader => {
            defer file::close(take reader);
            match await io::read_at(reader, 1, 1) {
                Data part => { return part.bytes[0]; },
                _ => { return -1; },
            }
        },
        OpenError code => { return if code > 0 { -2 } else { -3 }; },
    }
}

async fn expired() -> i64 {
    async scope g until time::after_ms(1) {
        match await io::open_reader(path) {
            Opened reader => { file::close(take reader); return 1; },
            OpenError code => { return -code; },
        }
    }
    return 0;
}

async fn invalid() -> bool {
    match await io::open_reader("before\0after") {
        Opened reader => { file::close(take reader); return false; },
        OpenError code => { return code > 0; },
    }
}

fn main() {
    format_uint(path, random_seed());
    print(task::run(bytes()));
    assert(write_file(path, "ab"));
    print(task::run(bytes()));
    print(task::run_virtual(expired()));
    print(task::run(bytes(), 0, 0, 0));
    print(task::run(invalid()));
    assert(delete_file(path));
}

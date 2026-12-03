// Read a file on the host event loop and copy its bytes to stdout.
import file;
import io;
import os;
import stream;
import task;

const usage = "usage: filescan [--first] FILE\n";
var input: u8[>..] = [];
struct Chunk { bytes: u8[4096], len: i64 }

async coro fn chunks() yields Chunk -> i64 {
    let opened = await io::open_reader(input);
    match take opened {
        OpenError code => { task::fail(code); },
        Opened reader => {
            defer file::close(take reader);
            var offset: i64 = 0;
            loop {
                match await io::read_at(reader, offset) {
                    Data part => {
                        offset += part.len;
                        yield Chunk { bytes: part.bytes, len: part.len };
                    },
                    Eof => { return offset; },
                    ReadError error => { task::fail(error.code); },
                }
            }
        },
    }
}

async fn copy(first: bool) -> i64 {
    async scope g {
        let reader = g.stream(chunks());
        loop {
            match await stream::next(reader) {
                Yield item => {
                    let part = item.value;
                    write_stdout(part.bytes[0..part.len]);
                    if first { return part.len; }
                },
                Done end => { return end.value; },
            }
        }
    }
}

fn main() {
    let argv = args();
    if argv.len == 2 && argv[1] == "--help" { write_stdout(usage); return; }
    let first = argv.len == 3 && argv[1] == "--first";
    if !first && (argv.len != 2 || argv[1] == "--first") { write_stderr(usage); exit(2); }
    input.append(argv[argv.len - 1]);
    match task::run(copy(first), 1, 0, 1) {
        Completed => { if !flush_stdout_checked() { write_stderr("filescan: write failed\n"); exit(1); } },
        Failed error => { write_stderr(str("filescan: ", input, ": I/O error ", error.code, "\n")); exit(1); },
        Cancelled => { write_stderr("filescan: cancelled\n"); exit(1); },
    }
}

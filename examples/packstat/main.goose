import os;
import packindex;

const usage = "usage: packstat sha1|sha256 INDEX\n";

fn fail(message: const u8[:]) {
    write_stderr(message);
    exit(2);
}

fn main() {
    let argv = args();
    if argv.len == 2 && argv[1] == "--help" {
        write_stdout(usage);
    } else {
        if argv.len != 3 { fail(usage); }
        let width = if argv[1] == "sha1" { 20 } else if argv[1] == "sha256" { 32 } else { 0 };
        if width == 0 { fail(usage); }
        var data: u8[>..] = [];
        if !read_file(argv[2], data) { fail(str("packstat: cannot read ", argv[2], "\n")); }
        let index, ok = packindex::open(data, width);
        if !ok { fail(str("packstat: invalid ", argv[1], " v2 pack index: ", argv[2], "\n")); }
        write_stdout(str("format ", argv[1], "\nobjects ", index.names.len / width,
                         "\nwide_offsets ", index.wide.len / 8, "\nindex_bytes ", data.len, "\n"));
    }
    if !flush_stdout_checked() { fail("packstat: cannot write stdout\n"); }
}

import os;
import packindex from "./packindex";

let usage = "usage: packidx INDEX OBJECT_ID [OBJECT_ID ...]\n";

fn fail(message: const u8[:]) {
    write_stderr(message);
    exit(2);
}

fn finish_output() {
    if !flush_stdout_checked() { fail("packidx: cannot write stdout\n"); }
}

fn main() {
    let argv = args();
    if argv.len == 2 && argv[1] == "--help" { write_stdout(usage); finish_output(); return; }
    if argv.len < 3 { fail(usage); }
    let length = argv[2].len;
    if length != 40 && length != 64 { fail("packidx: expected a full SHA-1 or SHA-256 object ID\n"); }
    let width = length / 2;
    var ids: u8[>..] = [];
    for arg in argv[2..] {
        if arg.len != length { fail("packidx: object IDs must have the same length\n"); }
        for i in width {
            let hi = ascii::hex_value(arg[2 * i]);
            let lo = ascii::hex_value(arg[2 * i + 1]);
            if hi < 0 || lo < 0 { fail("packidx: invalid hexadecimal object ID\n"); }
            ids.push((hi * 16 + lo) as u8);
        }
    }

    var data: u8[>..] = [];
    if !read_file(argv[1], data) { fail(str("packidx: cannot read ", argv[1], "\n")); }
    let index, ok = packindex::open(data, width);
    if !ok { fail("packidx: invalid v2 pack index for this object ID width\n"); }
    var missing = false;
    for i in argv.len - 2 {
        let offset, found = packindex::find_offset(index, ids[i * width..(i + 1) * width]);
        if found { write_stdout(str(offset, "\n")); }
        else { write_stdout("-\n"); missing = true; }
    }
    finish_output();
    if missing { exit(1); }
}

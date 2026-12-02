import os;
import packindex from "./packindex";

let usage = "usage: packidx INDEX OBJECT_ID [OBJECT_ID ...]\n       packidx INDEX --stdin sha1|sha256\n";

fn fail(message: const u8[:]) {
    write_stderr(message);
    exit(2);
}

fn finish_output() {
    if !flush_stdout_checked() { fail("packidx: cannot write stdout\n"); }
}

fn decode_id(text: const u8[:], bytes: u8[>..]&) -> bool {
    for i in text.len / 2 {
        let hi = ascii::hex_value(text[2 * i]);
        let lo = ascii::hex_value(text[2 * i + 1]);
        if hi < 0 || lo < 0 { return false; }
        bytes.push((hi * 16 + lo) as u8);
    }
    return true;
}

fn write_offset(index: packindex::Index, oid: const u8[:]) -> bool {
    let offset, found = packindex::find_offset(index, oid);
    if found { write_stdout(str(offset, "\n")); }
    else { write_stdout("-\n"); }
    return found;
}

fn query_stdin(index: packindex::Index) -> bool {
    var missing = false;
    var number = 1;
    loop {
        var line: u8[>..] = [];
        let status = read_line_status(line, index.width * 2);
        if status == 0 { break; }
        if status == -1 { fail(str("packidx: stdin:", number, ": cannot read input\n")); }
        if status == -2 || line.len != index.width * 2 {
            fail(str("packidx: stdin:", number, ": wrong object ID length\n"));
        }
        var oid: u8[>..] = [];
        if !decode_id(line, oid) { fail(str("packidx: stdin:", number, ": invalid hexadecimal object ID\n")); }
        if !write_offset(index, oid) { missing = true; }
        finish_output();
        number += 1;
    }
    return missing;
}

fn main() {
    let argv = args();
    if argv.len == 2 && argv[1] == "--help" { write_stdout(usage); finish_output(); return; }
    if argv.len < 3 { fail(usage); }
    let batch = argv[2] == "--stdin";
    var width = 0;
    var ids: u8[>..] = [];
    if batch {
        if argv.len != 4 { fail(usage); }
        if argv[3] == "sha1" { width = 20; }
        else if argv[3] == "sha256" { width = 32; }
        else { fail(usage); }
    } else {
        let length = argv[2].len;
        if length != 40 && length != 64 { fail("packidx: expected a full SHA-1 or SHA-256 object ID\n"); }
        width = length / 2;
        for arg in argv[2..] {
            if arg.len != length { fail("packidx: object IDs must have the same length\n"); }
            if !decode_id(arg, ids) { fail("packidx: invalid hexadecimal object ID\n"); }
        }
    }

    var data: u8[>..] = [];
    if !read_file(argv[1], data) { fail(str("packidx: cannot read ", argv[1], "\n")); }
    let index, ok = packindex::open(data, width);
    if !ok { fail("packidx: invalid v2 pack index for this object ID width\n"); }
    var missing = false;
    if batch { missing = query_stdin(index); }
    else {
        for i in argv.len - 2 {
            if !write_offset(index, ids[i * width..(i + 1) * width]) { missing = true; }
        }
    }
    finish_output();
    if missing { exit(1); }
}

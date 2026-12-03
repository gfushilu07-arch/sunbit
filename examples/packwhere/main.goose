import os;
import packindex;

const usage = "usage: packwhere OBJECT_ID INDEX [INDEX ...]\n";

fn fail(message: const u8[:]) {
    write_stderr(message);
    exit(2);
}

fn main() {
    let argv = args();
    if argv.len == 2 && argv[1] == "--help" {
        write_stdout(usage);
        if !flush_stdout_checked() { fail("packwhere: cannot write stdout\n"); }
        return;
    }
    if argv.len < 3 { fail(usage); }
    let name = argv[1];
    if name.len != 40 && name.len != 64 { fail("packwhere: expected a full SHA-1 or SHA-256 object ID\n"); }
    let width = name.len / 2;
    var oid: u8[32] = [0; 32];
    for i in width {
        let hi = ascii::hex_value(name[2 * i]);
        let lo = ascii::hex_value(name[2 * i + 1]);
        if hi < 0 || lo < 0 { fail("packwhere: invalid hexadecimal object ID\n"); }
        oid[i] = (hi * 16 + lo) as u8;
    }

    var matched = false;
    for path in argv[2..] {
        var data: u8[>..] = [];
        if !read_file(path, data) { fail(str("packwhere: cannot read ", path, "\n")); }
        let index, ok = packindex::open(data, width);
        if !ok { fail(str("packwhere: invalid v2 pack index for this object ID width: ", path, "\n")); }
        let offset, found = packindex::find_offset(index, oid[0..width]);
        if found {
            write_stdout(str(path, "\t", offset, "\n"));
            if !flush_stdout_checked() { fail("packwhere: cannot write stdout\n"); }
            matched = true;
        }
    }
    if !matched { exit(1); }
}

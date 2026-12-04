// Verify the unescaped, flat SHA256SUMS records produced by Sunbit releases.
import file;
import os;
import sha256;

let usage = "usage: sumcheck [MANIFEST]\n";
const record_limit = 8192;
let newline = byte_set("\n");

fn reserved_device(name: const u8[:]) -> bool {
    var end = 0;
    while end < name.len && name[end] != '.' { end += 1; }
    while end > 0 && name[end - 1] == ' ' { end -= 1; }
    if end < 3 || end > 7 { return false; }
    var stem: u8[7] = [0; 7];
    stem[..end].move_from(name[..end]);
    to_lower(stem[..end]);
    let base = stem[..end];
    if base == "nul" || base == "prn" || base == "con" || base == "aux" ||
       base == "conin$" || base == "conout$" { return true; }
    if base[..3] != "com" && base[..3] != "lpt" { return false; }
    let digit = base[3..];
    return (digit.len == 1 && digit[0] >= '1' && digit[0] <= '9') ||
           digit == "¹" || digit == "²" || digit == "³";
}

let forbidden = byte_set("<>:\"/\\|?*");
fn valid_name(name: const u8[:]) -> bool {
    if name.len == 0 { return false; }
    let last = name[name.len - 1];
    if last == '.' || last == ' ' || find_any(name, forbidden) >= 0 { return false; }
    for c in name { if c < 32 || c == 127 { return false; } }
    return !reserved_device(name);
}

fn decode_record(line: const u8[:], expected: u8[32]&) -> bool {
    if line.len <= 66 || line[64] != ' ' || (line[65] != ' ' && line[65] != '*') { return false; }
    if !valid_name(line[66..]) { return false; }
    for i in 32 {
        let hi = ascii::hex_value(line[2 * i]);
        let lo = ascii::hex_value(line[2 * i + 1]);
        if hi < 0 || lo < 0 { return false; }
        expected[i] = (hi * 16 + lo) as u8;
    }
    return true;
}

fn check_file(directory: const u8[:], name: const u8[:], expected: u8[32]) -> i64 {
    match file::open_reader(str(directory, name)) {
        OpenError error => { write_stderr(str("sumcheck: ", name, ": cannot open (", error, ")\n")); },
        Opened reader => {
            var state = sha256::init();
            var bytes: u8[>..] = [];
            var n = 0;
            loop {
                bytes.resize(0, 0);
                n = file::read_into(reader, bytes, 65536);
                if n <= 0 { break; }
                sha256::update(state, bytes);
            }
            let closed = file::close(take reader);
            if n < 0 { write_stderr(str("sumcheck: ", name, ": read failed\n")); }
            else if closed != 0 { write_stderr(str("sumcheck: ", name, ": close failed (", closed, ")\n")); }
            else if sha256::digest(state) == expected { write_stdout(str(name, ": OK\n")); return 0; }
        },
    }
    write_stdout(str(name, ": FAILED\n"));
    return 1;
}

fn check_line(line: const u8[:], manifest: const u8[:], directory: const u8[:], number: i64) -> i64 {
    var expected: u8[32] = [0; 32];
    if line.len > record_limit || !decode_record(line, expected) {
        write_stderr(str("sumcheck: ", manifest, ":", number, ": invalid checksum record\n"));
        return 2;
    }
    return check_file(directory, line[66..], expected);
}

fn check_manifest(reader: own file::Reader, manifest: const u8[:], directory: const u8[:]) -> i64 {
    var bytes: u8[>..] = [];
    var line:  u8[>..] = [];
    var number = 1;
    var status = 0;
    loop {
        bytes.resize(0, 0);
        let n = file::read_into(reader, bytes, 8192);
        if n < 0 { write_stderr(str("sumcheck: ", manifest, ": read failed\n")); status = 2; break; }
        if n == 0 {
            if line.len != 0 { status = max(status, check_line(line, manifest, directory, number)); }
            else if number == 1 { write_stderr(str("sumcheck: ", manifest, ": empty manifest\n")); status = 2; }
            break;
        }
        var at = 0;
        while at < n {
            let lf = find_any(bytes[at..], newline);
            let count = if lf < 0 { n - at } else { lf };
            // Keep room for CRLF and one byte to distinguish an overlong record.
            let keep = min(count, record_limit + 2 - line.len);
            line.append(bytes[at..at + keep]);
            if lf < 0 { break; }
            var end = line.len;
            if end > 0 && line[end - 1] == '\r' { end -= 1; }
            status = max(status, check_line(line[..end], manifest, directory, number));
            line.resize(0, 0);
            number += 1;
            at += lf + 1;
        }
    }
    let closed = file::close(take reader);
    if closed != 0 { write_stderr(str("sumcheck: ", manifest, ": close failed (", closed, ")\n")); return 2; }
    return status;
}

fn verify(manifest: const u8[:]) -> i64 {
    // Accept portable slash paths and Windows separators for the manifest argument.
    var path: u8[>..] = [];
    var prefix = 0;
    for c in manifest {
        if c == '/' || c == '\\' { path.push('/'); prefix = path.len; }
        else { path.push(c); }
    }
    if path.len >= 2 && ascii::is_alpha(path[0]) && path[1] == ':' && (path.len == 2 || path[2] != '/') {
        write_stderr(str("sumcheck: ", manifest, ": use an absolute drive path\n"));
        return 2;
    }
    match file::open_reader(path) {
        OpenError error => { write_stderr(str("sumcheck: ", manifest, ": cannot open (", error, ")\n")); return 2; },
        Opened reader => { return check_manifest(take reader, manifest, path[..prefix]); },
    }
}

fn main() {
    let argv = args();
    var status = 0;
    if argv.len == 2 && argv[1] == "--help" { write_stdout(usage); }
    else if argv.len == 1 { status = verify("SHA256SUMS"); }
    else if argv.len == 2 { status = verify(argv[1]); }
    else { write_stderr(usage); status = 2; }
    if !flush_stdout_checked() { write_stderr("sumcheck: cannot write stdout\n"); status = 2; }
    if status != 0 { exit(status); }
}

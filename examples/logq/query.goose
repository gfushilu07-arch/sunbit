import json;
import os;

// each_utf8 reports U+FFFD for malformed input and for the encoded scalar.
// Only the latter has those three UTF-8 bytes at this position.
fn valid_utf8(line: u8[:]) -> bool {
    var pos = 0;
    each_utf8(line) {
        if it == 0xFFFD {
            if pos + 3 > line.len || line[pos..pos + 3] != "�" {
                return false from valid_utf8;
            }
        }
        if it < 0x80 { pos += 1; }
        else if it < 0x800 { pos += 2; }
        else if it < 0x10000 { pos += 3; }
        else { pos += 4; }
    };
    return true;
}

fn query_line(line: u8[:], input: u8[:], number: i64, filter: bool, level: u8[:], count_only: bool) -> i64 {
    fn fail(reason: u8[:]) -> i64 { write_stderr(str(input, ":", number, ": ", reason, "\n")); return -1; }
    if !valid_utf8(line) { return fail("invalid UTF-8"); }
    var doc:     json::Node[>..] = [];
    var decoded: u8[>..]         = [];
    let root, error = json::parse(line, doc, decoded);
    guard root else { return fail(error); }
    match root.val {
        Obj => {},
        _ => { return fail("expected a JSON object"); },
    }
    if filter {
        let field, found = json::as_string(json::member(root, "level"));
        if !found || field != level { return 0; }
    }
    if !count_only { write_stdout(line); write_stdout("\n"); }
    return 1;
}

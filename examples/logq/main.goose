import os;
import query;

let usage = "usage: logq [--level VALUE] [--count] [FILE|-]\n";

fn usage_error() { write_stderr(usage); exit(2); }

fn finish_output() {
    if !flush_stdout_checked() { write_stderr("stdout: cannot write output\n"); exit(1); }
}

fn main() {
    let argv = args();
    var count_only = false;
    var level_arg = 0;
    var file_arg = 0;
    var i = 1;
    while i < argv.len {
        let option = argv[i];
        if option == "--help" { write_stdout(usage); finish_output(); return; }
        else if option == "--count" { count_only = true; }
        else if option == "--level" {
            i += 1;
            if i >= argv.len { usage_error(); }
            if argv[i].len >= 2 && argv[i][0..2] == "--" { usage_error(); }
            level_arg = i;
        } else {
            if file_arg != 0 || (option.len > 1 && option[0] == '-') { usage_error(); }
            file_arg = i;
        }
        i += 1;
    }

    let stdin = file_arg == 0 || argv[file_arg] == "-";
    let input: const u8[:] = if stdin { "stdin" } else { argv[file_arg] };
    var number = 0;
    var matches = 0;
    fn consume(line: u8[:]) {
        number += 1;
        matches += query_line(line, input, number, level_arg != 0, argv[level_arg], count_only);
    }

    if stdin {
        var line: u8[>..] = [];
        loop {
            let status = read_line_status(line);
            if status < 0 { write_stderr("stdin: cannot read input\n"); exit(1); }
            if status == 0 { break; }
            consume(line);
            line.clear();
        }
    } else {
        var offset = 0;
        var line: u8[>..] = [];
        loop {
            var chunk: u8[>..] = [];
            let size = read_file(input, offset, 65536, chunk);
            if size < 0 { write_stderr(str(input, ": cannot read file\n")); exit(1); }
            if size == 0 { break; }
            offset += size;
            var start = 0;
            for byte, at in chunk {
                if byte == '\n' {
                    line.append(chunk[start..at]);
                    let cr = line.len > 0 && line[line.len - 1] == '\r';
                    consume(line[0..line.len - (if cr { 1 } else { 0 })]);
                    line.clear();
                    start = at + 1;
                }
            }
            line.append(chunk[start..]);
        }
        if line.len > 0 { consume(line); }
    }
    if count_only { write_stdout(str(matches, "\n")); }
    finish_output();
}

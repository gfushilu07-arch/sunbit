import os;
import counter;

fn main() {
    let argv = args();
    if argv.len != 2 { write_stderr("usage: bytecount FILE\n"); exit(2); }
    let n = counter::bytes(argv[1]);
    if n < 0 { write_stderr("bytecount: cannot read file\n"); exit(1); }
    print(n);
}

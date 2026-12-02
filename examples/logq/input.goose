import os;

// Visit each nonempty 64 KiB chunk. Returning false stops the scan.
fn each_file_chunk<F>(path: const u8[:]) -> bool {
    var offset = 0;
    loop {
        var chunk: u8[>..] = [];
        let size = read_file(path, offset, 65536, chunk);
        if size < 0 { write_stderr(str(path, ": cannot read file\n")); return false; }
        if size == 0 { return true; }
        offset += size;
        if !F(chunk) { return false; }
    }
}

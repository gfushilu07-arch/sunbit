import file;

fn consume(reader: linear file::Reader) {
    file::close(take reader);
}

fn main() {
    match file::open_reader("unused") {
        Opened input => consume(take input),
        OpenError code => print(code),
    }
}

// lsp: hover 4:24 "reader: linear file::Reader"
// lsp: definition 4:24 -> 3:12
// lsp: hover 9:38 "input: linear file::Reader"
// lsp: definition 9:38 -> 9:16
// lsp: signature 4:18 "fn file::close(reader: linear file::Reader) -> i64" 0
// lsp: signature 9:35 "fn consume(reader: linear file::Reader)" 0

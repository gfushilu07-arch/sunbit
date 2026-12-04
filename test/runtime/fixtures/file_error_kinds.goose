import file;
import io;

fn main() {
    match file::open_reader("absent/source") {
        OpenError code => {
            print(code > 0, " ", file::error_kind(code));
            print(io::error_kind(code), " ", io::error_kind(-code));
        },
        Opened reader => { file::close(take reader); },
    }
    print(file::error_kind(-1), " ", file::error_kind(0));
    print(io::error_kind(-9223372036854775807 - 1), " ", io::error_kind(4294967298));
}

import file;
import io;
import task;

async fn check_bounds() -> i64 {
    match await io::create_new("bounds") {
        CreateError code => { return code; },
        Created writer => {
            defer file::close(take writer);
            let large: u8[4097] = [0; 4097];
            for i in 4 {
                let offset: i64 = if i == 0 { -1 } else if i == 1 { 9223372036854775807 } else { 0 };
                let n = if i == 2 { 0 } else if i == 3 { 4097 } else { 1 };
                match await io::write_at(writer, offset, large[0..n]) {
                    WriteError failure => { print(failure.code < 0, " ", failure.progress); },
                    Written result => { return 1; },
                }
            }
        },
    }
    return 0;
}
fn main() { print(task::run(check_bounds())); }

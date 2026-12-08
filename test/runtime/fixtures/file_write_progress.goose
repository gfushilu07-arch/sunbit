import file;
import io;
import task;

var close_status: i64 = 0;

async fn write_one(writer: linear file::Writer) {
    defer close_status = file::close(take writer);
    match await io::write_at(writer, 0, "abcd") {
        Written result => { print("written ", result.count); },
        WriteError error => { print("failure ", error.code, " ", io::error_kind(error.code), " ", error.progress); },
    }
    await task::checkpoint();
    print("unexpected continuation");
}

async fn attempt(early: bool) -> i64 {
    let path = if early { "early" } else { "cancel" };
    match await io::create_new(path) {
        Created writer => {
            async scope g {
                let child = g.spawn(write_one(take writer));
                await task::checkpoint();
                if early { return 7; }
                task::request_cancel(child);
                await task::join(take child);
            }
        },
        CreateError code => { task::fail(code); },
    }
    return 0;
}

fn main() {
    print(task::run(attempt(false)));
    print(close_status);
    close_status = 0;
    print(task::run(attempt(true)));
    print(close_status);
}

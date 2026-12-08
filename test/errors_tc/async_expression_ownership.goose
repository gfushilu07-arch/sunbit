import task;
import file;
fn close_at(r: linear file::Reader, n: i64) { file::close(take r); }
async fn child() -> i64 { await task::checkpoint(); return 9; }
// error: an owning or self-referential operand cannot be held across await
async fn run(r: linear file::Reader) { close_at(take r, await child()); }
fn main() {
    match file::open_reader("input") {
        Opened reader => { print(task::run(run(take reader))); },
        OpenError code => { print(code); },
    }
}

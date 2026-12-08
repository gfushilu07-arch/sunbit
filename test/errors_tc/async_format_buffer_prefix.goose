import task;
var buffer: u8[>..] = [];
async fn child() -> i64 { print(buffer); await task::checkpoint(); return 9; }
// error: append this argument before awaiting a later argument
async fn run() { format(&buffer, 4, await child()); }
fn main() { print(task::run(run())); }

import task;
struct Label { value: i64 }
fn format(out: u8[>..]&, label: Label) { print("rendered"); out.format(label.value); }
async fn child() -> i64 { await task::checkpoint(); return 9; }
// error: render this argument before awaiting a later argument
async fn run() { print(Label { value: 4 }, await child()); }
fn main() { print(task::run(run())); }

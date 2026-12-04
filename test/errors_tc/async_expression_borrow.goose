import task;
var bytes: u8[>..] = [1, 2];
async fn n() -> i64 { await task::checkpoint(); return 1; }
fn at(v: const u8[:], i: i64) -> u8 { return v[i]; }
// error: a value stored across a suspension must be fixed-size and contain no borrow
async fn bad() -> u8 { return at(bytes[0..1], await n()); }
fn main() { print(task::run(bad())); }

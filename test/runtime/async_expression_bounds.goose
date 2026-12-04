// runtime-debug: resolve the destination before entering the awaited child.
import task;
var a: i64[2] = [1, 2];
fn idx() -> i64 { print("index"); return 4; }
async fn item() -> i64 { print("entered child"); await task::checkpoint(); return 7; }
async fn probe() { a[idx()] = await item(); }
fn main() { print(task::run(probe())); }

// error: globals initialize in declaration order
coro fn sample() yields i64 { yield later; }
var active = sample();
let first = coro::resume(active);
let later = 5;
fn main() { print(first); }

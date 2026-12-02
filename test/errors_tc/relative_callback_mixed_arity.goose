// error: while saved is still used
// The same block also runs without an argument and then captures the outer function.
fn run<F>() { F(17); F(); }
fn expect(n: i64) { assert(n == 17); }
fn expect<F>(n: i64 = 42) { assert(F() == n); }

fn main() {
    var nodes: i64[>..] = [42];
    let saved .= nodes[0];
    fn it() -> i64 { saved }
    nodes.clear();
    run() { expect(it); };
}

// xfail: typecheck cannot clear nodes while saved is still used
// once always supplies an integer. The implicit parameter shadows the outer
// function even when both a value overload and a function overload exist.
fn once<F>() { F(17); }
fn expect(n: i64) { assert(n == 17); }
fn expect<F>() { assert(F() == 42); }

fn main() {
    var nodes: i64[>..] = [42];
    let saved .= nodes[0];
    fn it() -> i64 { saved }
    assert(it() == 42);
    nodes.clear();
    once() { expect(it); };
}

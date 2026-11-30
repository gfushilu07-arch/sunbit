// The nested function captures the inner integer. The outer reference has had its last use (§5.1).
fn captured_binding() {
    var nodes: i64[>..] = [42];
    let saved .= nodes[0];
    assert(saved == 42);
    {
        let saved = 17;
        fn value() -> i64 { saved }
        nodes.clear();
        assert(value() == 17);
    }
}

fn invoke<F>() -> i64 { F() }
fn identity(n: i64) -> i64 { n }

fn shadowed_argument() {
    var nodes: i64[>..] = [42];
    let saved .= nodes[0];
    fn value() -> i64 { saved }
    assert(invoke(value) == 42);
    nodes.clear();
    let value, other = 17, identity(value);
    assert(identity(value) == 17 && other == 17);
}

fn replaced_overload() {
    var nodes: i64[>..] = [42];
    let saved .= nodes[0];
    fn value() -> i64 { saved }
    assert(invoke(value) == 42);
    fn value() -> i64 { 17 }
    nodes.clear();
    assert(invoke(value) == 17);
}

fn once<F>() { F(17); }
fn expect(n: i64) { assert(n == 17); }
fn expect<F>() { assert(F() == 42); }

fn callback_parameter() {
    var nodes: i64[>..] = [42];
    let saved .= nodes[0];
    fn it() -> i64 { saved }
    assert(it() == 42);
    nodes.clear();
    once() { assert(identity(it) == 17 && it + 1 == 18); };
    once() { n => expect(n); };
}

fn main() {
    captured_binding();
    shadowed_argument();
    replaced_overload();
    callback_parameter();
}

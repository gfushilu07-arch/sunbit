import file;
struct Readers { a: linear file::Reader, b: linear file::Reader }

fn use_after_move(pair: Readers) {
    let a, b = take pair;
    file::close(take a);
    file::close(take b);
    // error: resource pair was already moved
    let x, y = take pair;
}
fn partial(pair: Readers) {
    // error: unpack all resource fields together
    let x = pair.a;
}
fn forged(a: linear file::Reader, b: linear file::Reader) -> Readers {
    // error: acquire each resource before assembling the bundle
    return Readers { a: a, b: take b };
}
fn leaked_field(pair: Readers) {
    // error: resource b leaves its scope without being consumed or closed
    let a, b = take pair;
    file::close(take a);
}
fn reserved(a: linear file::Reader, b: linear file::Reader) -> Readers {
    defer file::close(take a);
    // error: a is reserved for closing
    return Readers { a: take a, b: take b };
}
coro fn parked(a: linear file::Reader, b: linear file::Reader) yields i64 {
    let pair = Readers { a: take a, b: take b };
    // error: unpack resource bundle pair
    yield 1;
}
// error: unpack resource fields before passing them to a cold coroutine
coro fn suspended(pair: Readers) yields i64 {
    yield 1;
}

struct Tagged { reader: linear file::Reader, score: f64 }
fn score() -> i64 { return 2; }
fn computed_tag(r: linear file::Reader) -> Tagged {
    // error: evaluate bundle metadata before transferring the resources
    return Tagged { reader: take r, score: score() };
}

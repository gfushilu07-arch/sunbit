import file;

// error: resource r was already moved
fn twice(r: own file::Reader) {
    file::close(take r);
    file::close(take r);
}

// error: resource forgotten leaves its scope without being consumed or closed
fn forget(forgotten: own file::Reader) {}

// error: paths disagree about ownership of branched
fn conditional(branched: own file::Reader, flag: bool) {
    if flag { file::close(take branched); }
}

// error: paths disagree about ownership of repeated
fn backedge(repeated: own file::Reader) {
    for i in 2 { file::close(take repeated); }
}

// error: reserved is reserved for closing
fn double_registration(reserved: own file::Reader) {
    defer file::close(take reserved);
    defer file::close(take reserved);
}

// error: a defer can only capture resource borrowed for its registered close
fn deferred_borrow(borrowed: own file::Reader) {
    var bytes: u8[>..] = [];
    defer file::read_into(borrowed, bytes);
    file::close(take borrowed);
}

fn close(r: own file::Reader) { file::close(take r); }
// error: deferred ownership transfer requires the standard resource close operation
fn shadowed(r: own file::Reader) { defer close(take r); }

fn once<F>() { F(); }
// error: an owned resource cannot be captured
fn capture(r: own file::Reader) { once() { file::close(take r); } }

fn main() {}

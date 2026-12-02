import file;

// error: use take r to transfer ownership
fn copy(r: own file::Reader) {
    let alias = r;
    file::close(take alias);
    file::close(take r);
}

// error: an owned result must be consumed
fn discard() { file::open_reader("unused"); }

// error: cannot move a reader while the same call borrows it
fn overlap(r: own file::Reader) {
    var bytes: u8[>..] = [];
    file::read_into(r, bytes, { file::close(take r); 1 });
}

fn finish(r: own file::Reader, n: i64) { file::close(take r); }
fn escape() -> i64 { return 2 from parent; }
// error: evaluate this possibly nonlocal call before transferring the resource
fn parent(r: own file::Reader) -> i64 {
    finish(take r, escape());
    return 0;
}

// error: a resource cannot be stored in this location or borrowed by ordinary reference
fn ordinary_borrow(r: const own file::Reader&) {}

// error: the representation of an owned file reader is private
fn raw(r: own file::Reader) { print(r.token); file::close(take r); }

// error: the native file resource bridge is private
fn bridge() { file::native_close(0); }

fn duplicate<T>(value: T) -> T { return value; }
// error: resource value leaves its scope without being consumed or closed
fn generic(r: own file::Reader) { file::close(duplicate(take r)); }

// error: cannot overwrite a live resource
fn overwrite(a: own file::Reader, b: own file::Reader) {
    var slot = take a;
    slot = take b;
    file::close(take slot);
}

fn main() {}
